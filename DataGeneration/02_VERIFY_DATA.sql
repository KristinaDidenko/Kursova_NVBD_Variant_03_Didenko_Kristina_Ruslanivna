/* =====================================================================
   Варіант 7 «Облік кадрів»
   DataGeneration/02_VERIFY_DATA.sql — верифікація згенерованих даних (етап 2.4)
     1) кількість записів
     2) якість і реалістичність (розподіли, логічна цілісність)
     3) продуктивність запитів на великих обсягах
   ===================================================================== */
USE HR_OLTP;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
GO

PRINT N'===== 1. Кількість записів =====';
SELECT 'Employees' AS TableName, COUNT_BIG(*) AS Rows FROM dbo.Employees
UNION ALL SELECT 'PositionHistory', COUNT_BIG(*) FROM dbo.PositionHistory
UNION ALL SELECT 'Vacations',       COUNT_BIG(*) FROM dbo.Vacations
UNION ALL SELECT 'PayrollAccruals', COUNT_BIG(*) FROM dbo.PayrollAccruals
UNION ALL SELECT N'УСЬОГО',
    (SELECT COUNT_BIG(*) FROM dbo.Employees) + (SELECT COUNT_BIG(*) FROM dbo.PositionHistory)
  + (SELECT COUNT_BIG(*) FROM dbo.Vacations) + (SELECT COUNT_BIG(*) FROM dbo.PayrollAccruals);

PRINT N'===== 2. Чисельність на кінець кожного року, прийоми і звільнення =====';
WITH Y AS (SELECT TOP (20) 2005 + ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS Yr FROM sys.all_objects)
SELECT Y.Yr,
       (SELECT COUNT(*) FROM dbo.Employees e
         WHERE e.HireDate <= DATEFROMPARTS(Y.Yr, 12, 31)
           AND (e.TerminationDate IS NULL OR e.TerminationDate > DATEFROMPARTS(Y.Yr, 12, 31))) AS HeadcountYearEnd,
       (SELECT COUNT(*) FROM dbo.Employees e WHERE YEAR(e.HireDate) = Y.Yr)        AS Hired,
       (SELECT COUNT(*) FROM dbo.Employees e WHERE YEAR(e.TerminationDate) = Y.Yr) AS Terminated
FROM Y ORDER BY Y.Yr;

PRINT N'===== 3. Розподіли: стать, причини звільнення, категорії посад =====';
SELECT Gender, COUNT(*) AS Cnt FROM dbo.Employees GROUP BY Gender;
SELECT r.ReasonName, COUNT(*) AS Cnt
FROM dbo.Employees e JOIN dbo.TerminationReasons r ON r.TerminationReasonID = e.TerminationReasonID
GROUP BY r.ReasonName ORDER BY Cnt DESC;
SELECT p.Category, COUNT(*) AS ActiveEmployees, AVG(e.Salary) AS AvgSalary
FROM dbo.Employees e JOIN dbo.Positions p ON p.PositionID = e.PositionID
WHERE e.TerminationDate IS NULL GROUP BY p.Category;
SELECT ChangeReason, COUNT(*) AS Cnt FROM dbo.PositionHistory GROUP BY ChangeReason;
SELECT t.TypeName, COUNT(*) AS Cnt, AVG(v.DaysCount) AS AvgDays
FROM dbo.Vacations v JOIN dbo.VacationTypes t ON t.VacationTypeID = v.VacationTypeID
GROUP BY t.TypeName ORDER BY Cnt DESC;

PRINT N'===== 4. Логічна цілісність (усі значення мають бути 0) =====';
SELECT
  -- у кожного працівника рівно один «відкритий» або закритий датою звільнення останній запис історії
  (SELECT COUNT(*) FROM dbo.Employees e
    WHERE e.TerminationDate IS NULL
      AND (SELECT COUNT(*) FROM dbo.PositionHistory h WHERE h.EmployeeID = e.EmployeeID AND h.EndDate IS NULL) <> 1)
      AS ActiveWithoutOneOpenHistory,
  -- поточні відділ/посада/оклад збігаються з останнім записом історії
  (SELECT COUNT(*) FROM dbo.Employees e
    CROSS APPLY (SELECT TOP (1) * FROM dbo.PositionHistory h WHERE h.EmployeeID = e.EmployeeID ORDER BY h.StartDate DESC) h
    WHERE h.DepartmentID <> e.DepartmentID OR h.PositionID <> e.PositionID OR h.Salary <> e.Salary)
      AS CurrentDiffersFromHistory,
  -- записи історії одного працівника не перетинаються
  (SELECT COUNT(*) FROM dbo.PositionHistory a JOIN dbo.PositionHistory b
      ON a.EmployeeID = b.EmployeeID AND a.HistoryID < b.HistoryID
     AND a.StartDate <= ISNULL(b.EndDate, '9999-12-31') AND b.StartDate <= ISNULL(a.EndDate, '9999-12-31'))
      AS OverlappingHistory,
  -- відпустки, що перетинаються
  (SELECT COUNT(*) FROM dbo.Vacations a JOIN dbo.Vacations b
      ON a.EmployeeID = b.EmployeeID AND a.VacationID < b.VacationID
     AND a.Status <> N'Скасовано' AND b.Status <> N'Скасовано'
     AND a.StartDate <= b.EndDate AND b.StartDate <= a.EndDate)
      AS OverlappingVacations,
  -- відпустки поза періодом роботи
  (SELECT COUNT(*) FROM dbo.Vacations v JOIN dbo.Employees e ON e.EmployeeID = v.EmployeeID
    WHERE v.StartDate < e.HireDate OR v.EndDate > ISNULL(e.TerminationDate, '9999-12-31'))
      AS VacationsOutsideEmployment,
  -- нарахування поза періодом роботи
  (SELECT COUNT(*) FROM dbo.PayrollAccruals p JOIN dbo.Employees e ON e.EmployeeID = p.EmployeeID
    WHERE EOMONTH(p.PeriodStart) < e.HireDate OR p.PeriodStart > ISNULL(e.TerminationDate, '9999-12-31'))
      AS PayrollOutsideEmployment,
  -- оклад працюючих поза «вилкою» посади
  (SELECT COUNT(*) FROM dbo.Employees e JOIN dbo.Positions p ON p.PositionID = e.PositionID
    WHERE e.TerminationDate IS NULL AND (e.Salary < p.MinSalary OR e.Salary > p.MaxSalary))
      AS SalaryOutOfRange,
  -- відділи без керівника
  (SELECT COUNT(*) FROM dbo.Departments WHERE ManagerEmployeeID IS NULL) AS DepartmentsWithoutManager;

PRINT N'===== 5. «Брудні» дані для очищення в ETL =====';
SELECT
  SUM(CASE WHEN Phone IS NULL THEN 1 ELSE 0 END)                        AS PhoneEmpty,
  SUM(CASE WHEN Phone NOT LIKE '+380%' THEN 1 ELSE 0 END)               AS PhoneWrongFormat,
  SUM(CASE WHEN Email IS NULL THEN 1 ELSE 0 END)                        AS EmailEmpty,
  SUM(CASE WHEN Email COLLATE Latin1_General_CS_AS <> LOWER(Email) THEN 1 ELSE 0 END) AS EmailUpperCase,
  SUM(CASE WHEN City <> LTRIM(RTRIM(City)) OR City LIKE N'м. %' OR City COLLATE Ukrainian_CS_AS = LOWER(City) THEN 1 ELSE 0 END) AS CityDirty
FROM dbo.Employees;

PRINT N'===== 6. Продуктивність: час виконання типових запитів =====';
SET STATISTICS TIME ON;
-- фонд оплати праці по відділах за 2024 рік (≈ 50 000 рядків з ~900 000)
SELECT d.DepartmentName, SUM(p.GrossAmount) AS Fund2024
FROM dbo.PayrollAccruals p JOIN dbo.Departments d ON d.DepartmentID = p.DepartmentID
WHERE p.PeriodStart >= '2024-01-01' AND p.PeriodStart < '2025-01-01'
GROUP BY d.DepartmentName ORDER BY Fund2024 DESC;
-- середня кількість днів відпустки на працівника по роках
SELECT YEAR(StartDate) AS Yr, CAST(1.0 * SUM(DaysCount) / COUNT(DISTINCT EmployeeID) AS DECIMAL(6,1)) AS AvgDaysPerEmployee
FROM dbo.Vacations WHERE Status <> N'Скасовано'
GROUP BY YEAR(StartDate) ORDER BY Yr;
SET STATISTICS TIME OFF;
GO
