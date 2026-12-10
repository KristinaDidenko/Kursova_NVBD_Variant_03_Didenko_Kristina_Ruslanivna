/* =====================================================================
   Варіант 7 «Облік кадрів»
   06_TESTS.sql — тестування обмежень цілісності, тригерів, процедур і звітів.
   Запускати ПІСЛЯ генерації даних. Тестовий працівник у кінці видаляється.
   Очікуваний результат кожного тесту написано в коментарі.
   ===================================================================== */
USE HR_OLTP;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
GO

DECLARE @Dept INT = (SELECT DepartmentID FROM dbo.Departments WHERE DepartmentCode = 'D-03-01');
DECLARE @Dept2 INT = (SELECT DepartmentID FROM dbo.Departments WHERE DepartmentCode = 'D-03-04');
DECLARE @Prog INT = (SELECT PositionID FROM dbo.Positions WHERE PositionName = N'Програміст');
DECLARE @Lead INT = (SELECT PositionID FROM dbo.Positions WHERE PositionName = N'Керівник групи');
DECLARE @Emp INT, @Vac INT;

/* Т1. Прийом через процедуру -> тригер створює запис «Прийом» в історії */
EXEC dbo.usp_HireEmployee
     @LastName = N'Тестова', @FirstName = N'Олена', @MiddleName = N'Іванівна', @Gender = 'F',
     @BirthDate = '1998-05-10', @DepartmentID = @Dept, @PositionID = @Prog, @Salary = 45000,
     @HireDate = '2024-03-01', @NewEmployeeID = @Emp OUTPUT;
SELECT N'Т1 прийом' AS Test, ChangeReason, StartDate, EndDate, Salary
FROM dbo.PositionHistory WHERE EmployeeID = @Emp;                       -- 1 рядок «Прийом»

/* Т2. CHECK: оклад поза «вилкою» посади -> помилка 50004 */
BEGIN TRY
    UPDATE dbo.Employees SET Salary = 500 WHERE EmployeeID = @Emp;
    SELECT N'Т2 ПРОВАЛ: оклад 500 прийнято' AS Test;
END TRY
BEGIN CATCH
    SELECT N'Т2 OK' AS Test, ERROR_NUMBER() AS ErrNo, ERROR_MESSAGE() AS Msg;
END CATCH;

/* Т3. CHECK: дата звільнення раніша за дату прийому -> помилка */
BEGIN TRY
    UPDATE dbo.Employees SET TerminationDate = '2020-01-01', TerminationReasonID = 1 WHERE EmployeeID = @Emp;
    SELECT N'Т3 ПРОВАЛ' AS Test;
END TRY
BEGIN CATCH
    SELECT N'Т3 OK' AS Test, ERROR_NUMBER() AS ErrNo, ERROR_MESSAGE() AS Msg;
END CATCH;

/* Т4. Переведення з підвищенням -> закривається старий запис, з'являється «Підвищення» */
EXEC dbo.usp_TransferEmployee @EmployeeID = @Emp, @NewDepartmentID = @Dept2, @NewPositionID = @Lead, @NewSalary = 52000;
SELECT N'Т4 переведення' AS Test, ChangeReason, StartDate, EndDate, Salary
FROM dbo.PositionHistory WHERE EmployeeID = @Emp ORDER BY StartDate;    -- 2 рядки

/* Т5. Відпустка через процедуру -> OK */
EXEC dbo.usp_RegisterVacation @EmployeeID = @Emp, @VacationTypeID = 1,
     @StartDate = '2025-07-01', @EndDate = '2025-07-14', @NewVacationID = @Vac OUTPUT;
SELECT N'Т5 відпустка' AS Test, VacationID, DaysCount, Status FROM dbo.Vacations WHERE VacationID = @Vac;  -- 14 днів

/* Т6. Відпустка, що перетинається з попередньою -> помилка 50001 */
BEGIN TRY
    EXEC dbo.usp_RegisterVacation @EmployeeID = @Emp, @VacationTypeID = 5,
         @StartDate = '2025-07-10', @EndDate = '2025-07-20', @NewVacationID = @Vac OUTPUT;
    SELECT N'Т6 ПРОВАЛ' AS Test;
END TRY
BEGIN CATCH
    SELECT N'Т6 OK' AS Test, ERROR_NUMBER() AS ErrNo, ERROR_MESSAGE() AS Msg;
END CATCH;

/* Т7. Перевищення річного ліміту (24 дні щорічної) -> помилка 50003 */
BEGIN TRY
    EXEC dbo.usp_RegisterVacation @EmployeeID = @Emp, @VacationTypeID = 1,
         @StartDate = '2025-09-01', @EndDate = '2025-09-14', @NewVacationID = @Vac OUTPUT;
    SELECT N'Т7 ПРОВАЛ' AS Test;
END TRY
BEGIN CATCH
    SELECT N'Т7 OK' AS Test, ERROR_NUMBER() AS ErrNo, ERROR_MESSAGE() AS Msg;
END CATCH;

/* Т8. Відпустка до дати прийому -> помилка 50002 */
BEGIN TRY
    EXEC dbo.usp_RegisterVacation @EmployeeID = @Emp, @VacationTypeID = 4,
         @StartDate = '2023-05-01', @EndDate = '2023-05-03', @NewVacationID = @Vac OUTPUT;
    SELECT N'Т8 ПРОВАЛ' AS Test;
END TRY
BEGIN CATCH
    SELECT N'Т8 OK' AS Test, ERROR_NUMBER() AS ErrNo, ERROR_MESSAGE() AS Msg;
END CATCH;

/* Т9. Керівник з іншого відділу -> помилка 50005 */
BEGIN TRY
    UPDATE dbo.Departments SET ManagerEmployeeID = @Emp WHERE DepartmentID = @Dept;
    SELECT N'Т9 ПРОВАЛ' AS Test;
END TRY
BEGIN CATCH
    SELECT N'Т9 OK' AS Test, ERROR_NUMBER() AS ErrNo, ERROR_MESSAGE() AS Msg;
END CATCH;

/* Т10. FOREIGN KEY: неіснуючий відділ -> помилка 547 */
BEGIN TRY
    UPDATE dbo.Employees SET DepartmentID = 999999 WHERE EmployeeID = @Emp;
    SELECT N'Т10 ПРОВАЛ' AS Test;
END TRY
BEGIN CATCH
    SELECT N'Т10 OK' AS Test, ERROR_NUMBER() AS ErrNo, LEFT(ERROR_MESSAGE(), 120) AS Msg;
END CATCH;

/* Т11. Звільнення -> історія закрита датою звільнення, майбутня відпустка скасована */
EXEC dbo.usp_RegisterVacation @EmployeeID = @Emp, @VacationTypeID = 2,
     @StartDate = '2030-02-01', @EndDate = '2030-02-05', @NewVacationID = @Vac OUTPUT;
EXEC dbo.usp_TerminateEmployee @EmployeeID = @Emp, @TerminationDate = '2029-12-31', @TerminationReasonID = 1;
SELECT N'Т11 звільнення' AS Test,
       (SELECT COUNT(*) FROM dbo.PositionHistory WHERE EmployeeID = @Emp AND EndDate IS NULL) AS OpenHistoryRows, -- 0
       (SELECT Status FROM dbo.Vacations WHERE VacationID = @Vac) AS FutureVacationStatus;                       -- Скасовано

/* Т12. Функції */
SELECT N'Т12 функції' AS Test,
       dbo.fn_TenureYears(@Emp, '2026-03-01')   AS TenureYears,      -- 2.00
       dbo.fn_VacationDaysUsed(@Emp, 2025, NULL) AS VacationDays2025; -- 14

/* Прибирання тестових даних (ON DELETE CASCADE видаляє історію та відпустки) */
DELETE FROM dbo.Employees WHERE EmployeeID = @Emp;
GO

/* Т13. Процедури 5 обов'язкових звітів (виводимо перші рядки) */
DECLARE @D INT = (SELECT DepartmentID FROM dbo.Departments WHERE DepartmentCode = 'D-03');
DECLARE @E INT = (SELECT TOP (1) EmployeeID FROM dbo.PositionHistory GROUP BY EmployeeID ORDER BY COUNT(*) DESC);

CREATE TABLE #R1 (DepartmentName NVARCHAR(150), PersonnelNumber VARCHAR(10), FullName NVARCHAR(160), PositionName NVARCHAR(100),
                  Category NVARCHAR(20), Salary DECIMAL(12,2), HireDate DATE, TerminationDate DATE, TenureYears DECIMAL(5,2));
INSERT INTO #R1 EXEC dbo.usp_Report_DepartmentEmployees @DepartmentID = @D;
SELECT N'Звіт 1: працівників у ІТ-дирекції з підвідділами' AS Report, COUNT(*) AS Rows FROM #R1;

EXEC dbo.usp_Report_VacationUsage @DateFrom = '2025-01-01', @DateTo = '2025-12-31', @DepartmentID = @D;
EXEC dbo.usp_Report_EmployeeCertificate @EmployeeID = @E;
EXEC dbo.usp_Report_DepartmentsWithManagers;

CREATE TABLE #R5 (Yr INT, DepartmentName NVARCHAR(150), HeadcountStart INT, HeadcountEnd INT,
                  Hired INT, Terminated INT, TerminatedVoluntary INT, TurnoverRatePct DECIMAL(6,2));
INSERT INTO #R5 EXEC dbo.usp_Report_Turnover @YearFrom = 2023, @YearTo = 2025;
SELECT N'Звіт 5: плинність по роках (усі відділи)' AS Report, Yr,
       SUM(Hired) AS Hired, SUM(Terminated) AS Terminated,
       CAST(100.0 * SUM(Terminated) / ((SUM(HeadcountStart) + SUM(HeadcountEnd)) / 2.0) AS DECIMAL(6,2)) AS TurnoverPct
FROM #R5 GROUP BY Yr ORDER BY Yr;
GO
