/* =====================================================================
   Варіант 7 «Облік кадрів»
   02_DEMO_INCREMENTAL.sql — демонстрація інкрементного завантаження і SCD.
   Крок 1 (цей скрипт): змінюємо дані в HR_OLTP.
   Крок 2: запускаємо пакет 00_Master.dtsx (Visual Studio — F5, або DTExec).
   Крок 3: виконуємо блок «ПЕРЕВІРКА» внизу — видно нові версії в DimEmployee
           (SCD 2), оновлені телефони (SCD 1) і одну нову відпустку у FactVacation.
   ===================================================================== */
USE HR_OLTP;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;

-- Три працюючі працівники переїхали: SCD Type 2 (нова версія рядка)
DECLARE @Moved TABLE (EmployeeID INT);
INSERT INTO @Moved
SELECT TOP (3) EmployeeID FROM dbo.Employees
WHERE TerminationDate IS NULL AND City = N'Київ' ORDER BY EmployeeID DESC;
UPDATE dbo.Employees SET City = N'Львів' WHERE EmployeeID IN (SELECT EmployeeID FROM @Moved);

-- Двом працівникам змінили телефон: SCD Type 1 (перезапис)
UPDATE dbo.Employees SET Phone = '(067) 555-12-3' + RIGHT(CAST(EmployeeID AS VARCHAR(10)), 1)
WHERE EmployeeID IN (SELECT TOP (2) EmployeeID FROM dbo.Employees
                     WHERE TerminationDate IS NULL AND EmployeeID NOT IN (SELECT EmployeeID FROM @Moved)
                     ORDER BY EmployeeID DESC);

-- Нова відпустка: інкрементне завантаження факту (водяний знак VacationID)
DECLARE @E INT = (SELECT MIN(EmployeeID) FROM @Moved), @V INT;
EXEC dbo.usp_RegisterVacation @EmployeeID = @E, @VacationTypeID = 4,
     @StartDate = '2026-03-02', @EndDate = '2026-03-04', @NewVacationID = @V OUTPUT;

SELECT N'Змінено в OLTP' AS Step, EmployeeID, PersonnelNumber, City, Phone
FROM dbo.Employees WHERE EmployeeID IN (SELECT EmployeeID FROM @Moved)
   OR EmployeeID IN (SELECT TOP (2) EmployeeID FROM dbo.Employees WHERE Phone LIKE '(067) 555-12-3_' ORDER BY EmployeeID DESC);
GO

/* ======================= ПЕРЕВІРКА (після запуску 00_Master) =======================
USE HR_DW;
-- SCD 2: у переїхавших дві версії — стара (IsCurrent = 0, ValidTo заповнено) і нова
SELECT e.EmployeeID, e.EmployeeKey, e.FullName, e.City, e.Phone, e.ValidFrom, e.ValidTo, e.IsCurrent
FROM dbo.DimEmployee e
WHERE e.EmployeeID IN (SELECT EmployeeID FROM dbo.DimEmployee GROUP BY EmployeeID HAVING COUNT(*) > 1)
   OR e.Phone LIKE '+38067555123_'
ORDER BY e.EmployeeID, e.ValidFrom;

-- Журнал останнього запуску і нова відпустка
SELECT * FROM etl.vw_LastRun ORDER BY PackageName;
SELECT TOP (3) * FROM dbo.FactVacation ORDER BY VacationID DESC;
====================================================================================== */
