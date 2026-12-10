/* =====================================================================
   Варіант 7 «Облік кадрів»
   07_DEMO_QUERIES.sql — запити для демонстрації на захисті.
   Виділіть блок мишкою і натисніть F5 (виконується лише виділене).
   ===================================================================== */
USE HR_OLTP;
GO

/* ---- 1. Обсяг бази: скільки записів у кожній таблиці ---- */
SELECT t.name AS [Таблиця], SUM(p.rows) AS [Записів]
FROM sys.tables t
JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
GROUP BY t.name
ORDER BY [Записів] DESC;

/* ---- 2. Чисельність, прийоми та звільнення по роках ---- */
SELECT y.Yr AS [Рік],
       (SELECT COUNT(*) FROM dbo.Employees e
         WHERE e.HireDate <= DATEFROMPARTS(y.Yr, 12, 31)
           AND (e.TerminationDate IS NULL OR e.TerminationDate > DATEFROMPARTS(y.Yr, 12, 31))) AS [Чисельність на 31.12],
       (SELECT COUNT(*) FROM dbo.Employees e WHERE YEAR(e.HireDate) = y.Yr)        AS [Прийнято],
       (SELECT COUNT(*) FROM dbo.Employees e WHERE YEAR(e.TerminationDate) = y.Yr) AS [Звільнено]
FROM (SELECT TOP (20) 2005 + ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS Yr FROM sys.all_objects) y
ORDER BY y.Yr;

/* ---- 3. Кар'єра одного працівника (історія посад) ---- */
DECLARE @Emp INT = (SELECT TOP (1) EmployeeID FROM dbo.PositionHistory
                    GROUP BY EmployeeID HAVING COUNT(*) >= 5 ORDER BY EmployeeID);
EXEC dbo.usp_Report_EmployeeCertificate @EmployeeID = @Emp;

/* ---- 4. Звіт: відділи з керівниками ---- */
EXEC dbo.usp_Report_DepartmentsWithManagers;

/* ---- 5. Звіт: використання відпусток за 2025 рік з підсумками ---- */
EXEC dbo.usp_Report_VacationUsage @DateFrom = '2025-01-01', @DateTo = '2025-12-31';

/* ---- 6. Звіт: плинність кадрів 2021–2025 ---- */
EXEC dbo.usp_Report_Turnover @YearFrom = 2021, @YearTo = 2025;

/* ---- 7. Фонд оплати праці по дирекціях за 2025 рік ---- */
SELECT ISNULL(pd.DepartmentName, d.DepartmentName) AS [Дирекція],
       COUNT(DISTINCT p.EmployeeID) AS [Працівників],
       SUM(p.BaseAmount)  AS [Оклади, грн],
       SUM(p.BonusAmount) AS [Премії, грн],
       SUM(p.GrossAmount) AS [Разом, грн]
FROM dbo.PayrollAccruals p
JOIN dbo.Departments d       ON d.DepartmentID = p.DepartmentID
LEFT JOIN dbo.Departments pd ON pd.DepartmentID = d.ParentDepartmentID
WHERE p.PeriodStart >= '2025-01-01' AND p.PeriodStart < '2026-01-01'
GROUP BY ISNULL(pd.DepartmentName, d.DepartmentName)
ORDER BY [Разом, грн] DESC;

/* ---- 8. Робота тригера: спроба створити відпустку, що перетинається ---- */
DECLARE @E INT = (SELECT TOP (1) EmployeeID FROM dbo.Vacations
                  WHERE Status = N'Використано' AND VacationTypeID = 1 ORDER BY VacationID DESC);
DECLARE @S DATE = (SELECT TOP (1) StartDate FROM dbo.Vacations
                   WHERE EmployeeID = @E AND Status = N'Використано' ORDER BY StartDate DESC);
DECLARE @NewId INT;
BEGIN TRY
    EXEC dbo.usp_RegisterVacation @EmployeeID = @E, @VacationTypeID = 5,
         @StartDate = @S, @EndDate = @S, @NewVacationID = @NewId OUTPUT;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS [Код помилки], ERROR_MESSAGE() AS [Повідомлення тригера];
END CATCH;
