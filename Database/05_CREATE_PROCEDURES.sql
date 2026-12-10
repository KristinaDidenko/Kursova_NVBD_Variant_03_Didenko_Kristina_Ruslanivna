/* =====================================================================
   Варіант 7 «Облік кадрів»
   05_CREATE_PROCEDURES.sql — функції та збережені процедури
     • функції: стаж, використані дні відпустки, чисельність на дату, посада на дату
     • процедури операцій: прийом, переведення, звільнення, оформлення відпустки
     • процедури 5 обов'язкових звітів варіанту
   ===================================================================== */
USE HR_OLTP;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ============================ ФУНКЦІЇ ============================ */

-- Стаж працівника в роках (з дробовою частиною) на задану дату
CREATE OR ALTER FUNCTION dbo.fn_TenureYears (@EmployeeID INT, @AsOf DATE)
RETURNS DECIMAL(5,2)
AS
BEGIN
    DECLARE @Result DECIMAL(5,2);
    SELECT @Result = CAST(DATEDIFF(DAY, HireDate,
                          CASE WHEN TerminationDate IS NOT NULL AND TerminationDate < @AsOf
                               THEN TerminationDate ELSE @AsOf END) / 365.25 AS DECIMAL(5,2))
    FROM dbo.Employees
    WHERE EmployeeID = @EmployeeID AND HireDate <= @AsOf;
    RETURN ISNULL(@Result, 0);
END;
GO

-- Кількість використаних днів відпустки за рік (необов'язково — певного типу)
CREATE OR ALTER FUNCTION dbo.fn_VacationDaysUsed (@EmployeeID INT, @Year INT, @VacationTypeID TINYINT = NULL)
RETURNS INT
AS
BEGIN
    RETURN ISNULL((
        SELECT SUM(DaysCount)
        FROM dbo.Vacations
        WHERE EmployeeID = @EmployeeID
          AND Status <> N'Скасовано'
          AND StartDate >= DATEFROMPARTS(@Year, 1, 1)
          AND StartDate <  DATEFROMPARTS(@Year + 1, 1, 1)
          AND (@VacationTypeID IS NULL OR VacationTypeID = @VacationTypeID)
    ), 0);
END;
GO

-- Чисельність працівників кожного відділу на дату (таблична функція)
CREATE OR ALTER FUNCTION dbo.fn_HeadcountOnDate (@Date DATE)
RETURNS TABLE
AS
RETURN
    SELECT h.DepartmentID, COUNT(DISTINCT h.EmployeeID) AS Headcount
    FROM dbo.PositionHistory h
    WHERE h.StartDate <= @Date
      AND (h.EndDate IS NULL OR h.EndDate >= @Date)
    GROUP BY h.DepartmentID;
GO

-- Відділ, посада та оклад працівника на дату (таблична функція)
CREATE OR ALTER FUNCTION dbo.fn_EmployeePositionOnDate (@EmployeeID INT, @Date DATE)
RETURNS TABLE
AS
RETURN
    SELECT TOP (1) h.DepartmentID, h.PositionID, h.Salary, h.StartDate, h.EndDate
    FROM dbo.PositionHistory h
    WHERE h.EmployeeID = @EmployeeID
      AND h.StartDate <= @Date
      AND (h.EndDate IS NULL OR h.EndDate >= @Date)
    ORDER BY h.StartDate DESC;
GO

/* ===================== ПРОЦЕДУРИ ОПЕРАЦІЙ ===================== */

-- Прийом на роботу. Табельний номер генерується автоматично.
-- Запис «Прийом» в історії посад створює тригер trg_Employees_History.
CREATE OR ALTER PROCEDURE dbo.usp_HireEmployee
    @LastName      NVARCHAR(50),
    @FirstName     NVARCHAR(50),
    @MiddleName    NVARCHAR(50) = NULL,
    @Gender        CHAR(1),
    @BirthDate     DATE,
    @Phone         VARCHAR(25)  = NULL,
    @Email         VARCHAR(120) = NULL,
    @City          NVARCHAR(60) = NULL,
    @DepartmentID  INT,
    @PositionID    INT,
    @Salary        DECIMAL(12,2),
    @HireDate      DATE = NULL,
    @NewEmployeeID INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @HireDate = ISNULL(@HireDate, CAST(GETDATE() AS DATE));

    BEGIN TRANSACTION;
        DECLARE @NextNumber INT =
            ISNULL((SELECT MAX(CAST(SUBSTRING(PersonnelNumber, 3, 8) AS INT))
                    FROM dbo.Employees WITH (UPDLOCK, HOLDLOCK)), 0) + 1;

        INSERT INTO dbo.Employees (PersonnelNumber, LastName, FirstName, MiddleName, Gender, BirthDate,
                                   Phone, Email, City, HireDate, DepartmentID, PositionID, Salary)
        VALUES ('TN' + RIGHT('00000000' + CAST(@NextNumber AS VARCHAR(8)), 8),
                @LastName, @FirstName, @MiddleName, @Gender, @BirthDate,
                @Phone, @Email, @City, @HireDate, @DepartmentID, @PositionID, @Salary);

        SET @NewEmployeeID = SCOPE_IDENTITY();
    COMMIT TRANSACTION;
END;
GO

-- Переведення / підвищення / зміна окладу (NULL = залишити без змін)
CREATE OR ALTER PROCEDURE dbo.usp_TransferEmployee
    @EmployeeID       INT,
    @NewDepartmentID  INT           = NULL,
    @NewPositionID    INT           = NULL,
    @NewSalary        DECIMAL(12,2) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Employees WHERE EmployeeID = @EmployeeID AND TerminationDate IS NULL)
        THROW 50010, N'Працівника не знайдено або його звільнено.', 1;

    BEGIN TRANSACTION;
        -- якщо керівник переходить в інший відділ, відділ залишається без керівника
        IF @NewDepartmentID IS NOT NULL
            UPDATE dbo.Departments
               SET ManagerEmployeeID = NULL
             WHERE ManagerEmployeeID = @EmployeeID AND DepartmentID <> @NewDepartmentID;

        UPDATE dbo.Employees
           SET DepartmentID = ISNULL(@NewDepartmentID, DepartmentID),
               PositionID   = ISNULL(@NewPositionID,   PositionID),
               Salary       = ISNULL(@NewSalary,       Salary)
         WHERE EmployeeID = @EmployeeID;
    COMMIT TRANSACTION;
END;
GO

-- Звільнення. Відпустки після дати звільнення скасовуються.
CREATE OR ALTER PROCEDURE dbo.usp_TerminateEmployee
    @EmployeeID          INT,
    @TerminationDate     DATE,
    @TerminationReasonID TINYINT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Employees
                   WHERE EmployeeID = @EmployeeID AND TerminationDate IS NULL AND HireDate <= @TerminationDate)
        THROW 50011, N'Працівника не знайдено, його вже звільнено або дата звільнення раніша за дату прийому.', 1;

    BEGIN TRANSACTION;
        UPDATE dbo.Vacations
           SET Status = N'Скасовано'
         WHERE EmployeeID = @EmployeeID
           AND EndDate > @TerminationDate
           AND Status IN (N'Заплановано', N'Затверджено');

        UPDATE dbo.Employees
           SET TerminationDate     = @TerminationDate,
               TerminationReasonID = @TerminationReasonID
         WHERE EmployeeID = @EmployeeID;
    COMMIT TRANSACTION;
END;
GO

-- Оформлення відпустки. Перевірки (перетин, межі роботи, ліміт) — у тригері.
CREATE OR ALTER PROCEDURE dbo.usp_RegisterVacation
    @EmployeeID     INT,
    @VacationTypeID TINYINT,
    @StartDate      DATE,
    @EndDate        DATE,
    @NewVacationID  INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Today DATE = CAST(GETDATE() AS DATE);

    INSERT INTO dbo.Vacations (EmployeeID, VacationTypeID, StartDate, EndDate, Status, RequestDate)
    VALUES (@EmployeeID, @VacationTypeID, @StartDate, @EndDate,
            CASE WHEN @EndDate < @Today THEN N'Використано' ELSE N'Затверджено' END,
            CASE WHEN @Today < @StartDate THEN @Today ELSE @StartDate END);

    SET @NewVacationID = SCOPE_IDENTITY();
END;
GO

/* ===================== ПРОЦЕДУРИ ЗВІТІВ ===================== */

-- Звіт 1. Список працівників відділу (з підвідділами — за бажанням)
CREATE OR ALTER PROCEDURE dbo.usp_Report_DepartmentEmployees
    @DepartmentID          INT,
    @IncludeSubDepartments BIT = 1,
    @OnlyActive            BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    WITH Tree AS (
        SELECT DepartmentID FROM dbo.Departments WHERE DepartmentID = @DepartmentID
        UNION ALL
        SELECT d.DepartmentID
        FROM dbo.Departments d
        JOIN Tree t ON d.ParentDepartmentID = t.DepartmentID
        WHERE @IncludeSubDepartments = 1
    )
    SELECT  d.DepartmentName,
            e.PersonnelNumber,
            e.LastName + N' ' + e.FirstName + ISNULL(N' ' + e.MiddleName, N'') AS FullName,
            p.PositionName,
            p.Category,
            e.Salary,
            e.HireDate,
            e.TerminationDate,
            dbo.fn_TenureYears(e.EmployeeID, CAST(GETDATE() AS DATE)) AS TenureYears
    FROM Tree t
    JOIN dbo.Departments d ON d.DepartmentID = t.DepartmentID
    JOIN dbo.Employees   e ON e.DepartmentID = t.DepartmentID
    JOIN dbo.Positions   p ON p.PositionID   = e.PositionID
    WHERE @OnlyActive = 0 OR e.TerminationDate IS NULL
    ORDER BY d.DepartmentName, e.LastName, e.FirstName;
END;
GO

-- Звіт 2. Використання відпусток з підсумками (по відділу, типу і загалом — ROLLUP)
CREATE OR ALTER PROCEDURE dbo.usp_Report_VacationUsage
    @DateFrom     DATE,
    @DateTo       DATE,
    @DepartmentID INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT  CASE WHEN GROUPING(d.DepartmentName) = 1 THEN N'УСЬОГО' ELSE d.DepartmentName END AS DepartmentName,
            CASE WHEN GROUPING(t.TypeName) = 1 AND GROUPING(d.DepartmentName) = 0 THEN N'Разом по відділу'
                 ELSE t.TypeName END AS VacationType,
            COUNT(*)                     AS VacationsCount,
            COUNT(DISTINCT v.EmployeeID) AS EmployeesCount,
            SUM(v.DaysCount)             AS TotalDays,
            CAST(AVG(1.0 * v.DaysCount) AS DECIMAL(6,1)) AS AvgDays
    FROM dbo.Vacations v
    JOIN dbo.Employees     e ON e.EmployeeID     = v.EmployeeID
    -- відділ на момент початку відпустки, а не поточний
    CROSS APPLY dbo.fn_EmployeePositionOnDate(v.EmployeeID, v.StartDate) pos
    JOIN dbo.Departments   d ON d.DepartmentID   = pos.DepartmentID
    JOIN dbo.VacationTypes t ON t.VacationTypeID = v.VacationTypeID
    WHERE v.Status <> N'Скасовано'
      AND v.StartDate BETWEEN @DateFrom AND @DateTo
      AND (@DepartmentID IS NULL OR pos.DepartmentID = @DepartmentID)
    GROUP BY ROLLUP (d.DepartmentName, t.TypeName)
    ORDER BY GROUPING(d.DepartmentName), d.DepartmentName, GROUPING(t.TypeName), t.TypeName;
END;
GO

-- Звіт 3. Довідка працівника про посаду та оклад (поточні дані + вся історія)
CREATE OR ALTER PROCEDURE dbo.usp_Report_EmployeeCertificate
    @EmployeeID INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT  e.PersonnelNumber,
            e.LastName + N' ' + e.FirstName + ISNULL(N' ' + e.MiddleName, N'') AS FullName,
            e.BirthDate,
            e.HireDate,
            e.TerminationDate,
            cd.DepartmentName AS CurrentDepartment,
            cp.PositionName   AS CurrentPosition,
            e.Salary          AS CurrentSalary,
            dbo.fn_TenureYears(e.EmployeeID, CAST(GETDATE() AS DATE)) AS TenureYears,
            -- рядки історії
            h.StartDate,
            h.EndDate,
            hd.DepartmentName AS HistDepartment,
            hp.PositionName   AS HistPosition,
            h.Salary          AS HistSalary,
            h.ChangeReason
    FROM dbo.Employees e
    JOIN dbo.Departments     cd ON cd.DepartmentID = e.DepartmentID
    JOIN dbo.Positions       cp ON cp.PositionID   = e.PositionID
    JOIN dbo.PositionHistory h  ON h.EmployeeID    = e.EmployeeID
    JOIN dbo.Departments     hd ON hd.DepartmentID = h.DepartmentID
    JOIN dbo.Positions       hp ON hp.PositionID   = h.PositionID
    WHERE e.EmployeeID = @EmployeeID
    ORDER BY h.StartDate;
END;
GO

-- Звіт 4. Список відділів з керівниками
CREATE OR ALTER PROCEDURE dbo.usp_Report_DepartmentsWithManagers
AS
BEGIN
    SET NOCOUNT ON;
    SELECT  d.DepartmentCode,
            d.DepartmentName,
            pd.DepartmentName AS ParentDepartment,
            d.City,
            m.LastName + N' ' + m.FirstName + ISNULL(N' ' + m.MiddleName, N'') AS ManagerName,
            mp.PositionName  AS ManagerPosition,
            m.Phone          AS ManagerPhone,
            (SELECT COUNT(*) FROM dbo.Employees e
             WHERE e.DepartmentID = d.DepartmentID AND e.TerminationDate IS NULL) AS Headcount
    FROM dbo.Departments d
    LEFT JOIN dbo.Departments pd ON pd.DepartmentID = d.ParentDepartmentID
    LEFT JOIN dbo.Employees   m  ON m.EmployeeID    = d.ManagerEmployeeID
    LEFT JOIN dbo.Positions   mp ON mp.PositionID   = m.PositionID
    WHERE d.IsActive = 1
    ORDER BY d.DepartmentCode;
END;
GO

-- Звіт 5. Аналіз плинності кадрів по роках і відділах.
-- Коефіцієнт плинності = звільнені / середня чисельність × 100 %
-- (середня чисельність = (на початок року + на кінець року) / 2)
CREATE OR ALTER PROCEDURE dbo.usp_Report_Turnover
    @YearFrom INT,
    @YearTo   INT
AS
BEGIN
    SET NOCOUNT ON;
    WITH Years AS (
        SELECT @YearFrom AS Y
        UNION ALL SELECT Y + 1 FROM Years WHERE Y < @YearTo
    ),
    Moves AS (   -- прийоми та звільнення з відділом на дату події
        SELECT YEAR(e.HireDate) AS Y, ph.DepartmentID, 1 AS Hired, 0 AS Fired, 0 AS Voluntary
        FROM dbo.Employees e
        JOIN dbo.PositionHistory ph ON ph.EmployeeID = e.EmployeeID AND ph.StartDate = e.HireDate
        UNION ALL
        SELECT YEAR(e.TerminationDate), ph.DepartmentID, 0, 1, CAST(r.IsVoluntary AS INT)
        FROM dbo.Employees e
        JOIN dbo.TerminationReasons r ON r.TerminationReasonID = e.TerminationReasonID
        JOIN dbo.PositionHistory ph ON ph.EmployeeID = e.EmployeeID AND ph.EndDate = e.TerminationDate
        WHERE e.TerminationDate IS NOT NULL
    )
    SELECT  y.Y AS [Year],
            d.DepartmentName,
            ISNULL(hs.Headcount, 0) AS HeadcountStart,
            ISNULL(he.Headcount, 0) AS HeadcountEnd,
            ISNULL(m.Hired, 0)      AS Hired,
            ISNULL(m.Fired, 0)      AS Terminated,
            ISNULL(m.Voluntary, 0)  AS TerminatedVoluntary,
            CAST(CASE WHEN ISNULL(hs.Headcount, 0) + ISNULL(he.Headcount, 0) = 0 THEN 0
                      ELSE 100.0 * ISNULL(m.Fired, 0) / ((hs.Headcount + he.Headcount) / 2.0) END
                 AS DECIMAL(6,2)) AS TurnoverRatePct
    FROM Years y
    CROSS JOIN dbo.Departments d
    OUTER APPLY (SELECT Headcount FROM dbo.fn_HeadcountOnDate(DATEFROMPARTS(y.Y, 1, 1))
                 WHERE DepartmentID = d.DepartmentID) hs
    OUTER APPLY (SELECT Headcount FROM dbo.fn_HeadcountOnDate(DATEFROMPARTS(y.Y, 12, 31))
                 WHERE DepartmentID = d.DepartmentID) he
    OUTER APPLY (SELECT SUM(Hired) AS Hired, SUM(Fired) AS Fired, SUM(Voluntary) AS Voluntary
                 FROM Moves mv WHERE mv.Y = y.Y AND mv.DepartmentID = d.DepartmentID) m
    ORDER BY y.Y, d.DepartmentName
    OPTION (MAXRECURSION 200);
END;
GO
