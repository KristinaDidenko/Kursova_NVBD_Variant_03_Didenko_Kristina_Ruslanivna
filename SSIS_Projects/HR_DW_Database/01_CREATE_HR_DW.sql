/* =====================================================================
   Варіант 7 «Облік кадрів»
   SSIS_Projects/HR_DW_Database/01_CREATE_HR_DW.sql
   Сховище даних HR_DW: схема «зірка» (6 вимірів, 3 таблиці фактів,
   1 агрегат), службові таблиці ETL (журнал, помилки, водяні знаки)
   і процедури, які викликають пакети SSIS через Execute SQL Task.

   Схеми:  dbo — виміри та факти;  stg — проміжні таблиці;  etl — аудит ETL.
   ⚠️ Скрипт видаляє і перестворює базу HR_DW.
   ===================================================================== */
USE master;
GO
IF DB_ID(N'HR_DW') IS NOT NULL
BEGIN
    ALTER DATABASE HR_DW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE HR_DW;
END;
GO
CREATE DATABASE HR_DW COLLATE Ukrainian_CI_AS;
GO
ALTER DATABASE HR_DW SET RECOVERY SIMPLE;
GO
USE HR_DW;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE SCHEMA stg;
GO
CREATE SCHEMA etl;
GO

/* =====================================================================
   ВИМІРИ
   ===================================================================== */

/* ---- Календар: ієрархія Рік → Квартал → Місяць → День ---- */
CREATE TABLE dbo.DimDate (
    DateKey         INT           NOT NULL,   -- yyyymmdd
    FullDate        DATE          NOT NULL,
    [Year]          SMALLINT      NOT NULL,
    [Quarter]       TINYINT       NOT NULL,
    QuarterName     NVARCHAR(12)  NOT NULL,   -- «2025 Q3»
    [Month]         TINYINT       NOT NULL,
    MonthName       NVARCHAR(12)  NOT NULL,   -- «Липень»
    YearMonth       NVARCHAR(16)  NOT NULL,   -- «2025-07 Липень»
    DayOfMonth      TINYINT       NOT NULL,
    DayOfWeek       TINYINT       NOT NULL,   -- 1 = понеділок
    DayName         NVARCHAR(12)  NOT NULL,
    WeekOfYear      TINYINT       NOT NULL,   -- ISO-тиждень
    IsWeekend       BIT           NOT NULL,
    IsHoliday       BIT           NOT NULL CONSTRAINT DF_DimDate_IsHoliday DEFAULT (0),
    HolidayName     NVARCHAR(100) NULL,
    IsWorkday       BIT           NOT NULL,
    CONSTRAINT PK_DimDate PRIMARY KEY CLUSTERED (DateKey),
    CONSTRAINT UQ_DimDate_FullDate UNIQUE (FullDate)
);
GO

/* ---- Відділи (з дирекцією — денормалізована ієрархія) — SCD Type 1 ---- */
CREATE TABLE dbo.DimDepartment (
    DepartmentKey    INT IDENTITY(1,1) NOT NULL,
    DepartmentID     INT               NOT NULL,   -- бізнес-ключ з HR_OLTP
    DepartmentCode   VARCHAR(10)       NOT NULL,
    DepartmentName   NVARCHAR(150)     NOT NULL,
    DirectorateCode  VARCHAR(10)       NOT NULL,
    DirectorateName  NVARCHAR(150)     NOT NULL,
    City             NVARCHAR(60)      NOT NULL,
    IsActive         BIT               NOT NULL,
    LoadDate         DATETIME2(0)      NOT NULL CONSTRAINT DF_DimDepartment_LoadDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_DimDepartment PRIMARY KEY CLUSTERED (DepartmentKey),
    CONSTRAINT UQ_DimDepartment_BK UNIQUE (DepartmentID)
);
GO

/* ---- Посади — SCD Type 1 ---- */
CREATE TABLE dbo.DimPosition (
    PositionKey   INT IDENTITY(1,1) NOT NULL,
    PositionID    INT               NOT NULL,
    PositionName  NVARCHAR(100)     NOT NULL,
    Category      NVARCHAR(20)      NOT NULL,
    MinSalary     DECIMAL(12,2)     NOT NULL,
    MaxSalary     DECIMAL(12,2)     NOT NULL,
    SalaryBand    NVARCHAR(30)      NOT NULL,   -- обчислюється в SSIS (Derived Column)
    LoadDate      DATETIME2(0)      NOT NULL CONSTRAINT DF_DimPosition_LoadDate DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_DimPosition PRIMARY KEY CLUSTERED (PositionKey),
    CONSTRAINT UQ_DimPosition_BK UNIQUE (PositionID)
);
GO

/* ---- Типи відпусток — SCD Type 1 ---- */
CREATE TABLE dbo.DimVacationType (
    VacationTypeKey  INT IDENTITY(1,1) NOT NULL,
    VacationTypeID   TINYINT           NOT NULL,
    TypeName         NVARCHAR(60)      NOT NULL,
    PaidLabel        NVARCHAR(20)      NOT NULL,   -- «Оплачувана» / «Неоплачувана»
    MaxDaysPerYear   SMALLINT          NULL,
    CONSTRAINT PK_DimVacationType PRIMARY KEY CLUSTERED (VacationTypeKey),
    CONSTRAINT UQ_DimVacationType_BK UNIQUE (VacationTypeID)
);
GO

/* ---- Причини звільнення — SCD Type 1 ---- */
CREATE TABLE dbo.DimTerminationReason (
    TerminationReasonKey  INT IDENTITY(1,1) NOT NULL,
    TerminationReasonID   TINYINT           NOT NULL,
    ReasonName            NVARCHAR(80)      NOT NULL,
    VoluntaryLabel        NVARCHAR(30)      NOT NULL,
    CONSTRAINT PK_DimTerminationReason PRIMARY KEY CLUSTERED (TerminationReasonKey),
    CONSTRAINT UQ_DimTerminationReason_BK UNIQUE (TerminationReasonID)
);
GO

/* ---- Працівники — SCD Type 2 (місто проживання),
        Type 1 (ПІБ, контакти, статус, дата звільнення) ---- */
CREATE TABLE dbo.DimEmployee (
    EmployeeKey      INT IDENTITY(1,1) NOT NULL,
    EmployeeID       INT               NOT NULL,   -- бізнес-ключ
    PersonnelNumber  VARCHAR(10)       NOT NULL,
    FullName         NVARCHAR(160)     NOT NULL,
    Gender           NVARCHAR(10)      NOT NULL,   -- «Чоловік» / «Жінка»
    BirthDate        DATE              NOT NULL,
    AgeGroup         NVARCHAR(20)      NOT NULL,   -- вік на кінець 2025 р.
    Phone            NVARCHAR(20)      NULL,       -- очищено: +380XXXXXXXXX
    Email            NVARCHAR(120)     NULL,       -- очищено: нижній регістр
    City             NVARCHAR(60)      NOT NULL,   -- очищено; SCD Type 2
    HireDate         DATE              NOT NULL,
    TerminationDate  DATE              NULL,
    EmployeeStatus   NVARCHAR(20)      NOT NULL,   -- «Працює» / «Звільнений»
    ValidFrom        DATE              NOT NULL,
    ValidTo          DATE              NULL,       -- NULL = поточна версія
    IsCurrent        BIT               NOT NULL,
    CONSTRAINT PK_DimEmployee PRIMARY KEY CLUSTERED (EmployeeKey)
);
GO
CREATE UNIQUE INDEX UX_DimEmployee_Current ON dbo.DimEmployee (EmployeeID) WHERE IsCurrent = 1;
CREATE INDEX IX_DimEmployee_BK ON dbo.DimEmployee (EmployeeID, ValidFrom);
GO

/* ---- «Невідомі» члени вимірів (ключ -1) для фактів без значення ---- */
SET IDENTITY_INSERT dbo.DimDepartment ON;
INSERT INTO dbo.DimDepartment (DepartmentKey, DepartmentID, DepartmentCode, DepartmentName, DirectorateCode, DirectorateName, City, IsActive)
VALUES (-1, -1, 'N/A', N'Невідомо', 'N/A', N'Невідомо', N'Невідомо', 0);
SET IDENTITY_INSERT dbo.DimDepartment OFF;
SET IDENTITY_INSERT dbo.DimPosition ON;
INSERT INTO dbo.DimPosition (PositionKey, PositionID, PositionName, Category, MinSalary, MaxSalary, SalaryBand)
VALUES (-1, -1, N'Невідомо', N'Невідомо', 0, 0, N'Невідомо');
SET IDENTITY_INSERT dbo.DimPosition OFF;
SET IDENTITY_INSERT dbo.DimTerminationReason ON;
INSERT INTO dbo.DimTerminationReason (TerminationReasonKey, TerminationReasonID, ReasonName, VoluntaryLabel)
VALUES (-1, 0, N'Не застосовується', N'Не застосовується');
SET IDENTITY_INSERT dbo.DimTerminationReason OFF;
GO

/* =====================================================================
   ФАКТИ
   ===================================================================== */

/* ---- Нарахування окладу: зерно «працівник × місяць» (≈ 5,9 млн) ---- */
CREATE TABLE dbo.FactPayroll (
    AccrualID      BIGINT        NOT NULL,   -- виродженний вимір (ID з OLTP)
    DateKey        INT           NOT NULL,   -- перше число місяця
    EmployeeKey    INT           NOT NULL,
    DepartmentKey  INT           NOT NULL,
    PositionKey    INT           NOT NULL,
    WorkedDays     TINYINT       NOT NULL,
    BaseAmount     DECIMAL(12,2) NOT NULL,
    BonusAmount    DECIMAL(12,2) NOT NULL,
    GrossAmount    DECIMAL(13,2) NOT NULL,
    HasBonus       BIT           NOT NULL,   -- Derived Column
    LoadLogID      INT           NOT NULL,
    CONSTRAINT PK_FactPayroll PRIMARY KEY CLUSTERED (AccrualID),
    CONSTRAINT FK_FactPayroll_Date       FOREIGN KEY (DateKey)       REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactPayroll_Employee   FOREIGN KEY (EmployeeKey)   REFERENCES dbo.DimEmployee (EmployeeKey),
    CONSTRAINT FK_FactPayroll_Department FOREIGN KEY (DepartmentKey) REFERENCES dbo.DimDepartment (DepartmentKey),
    CONSTRAINT FK_FactPayroll_Position   FOREIGN KEY (PositionKey)   REFERENCES dbo.DimPosition (PositionKey)
);
GO
CREATE INDEX IX_FactPayroll_Date ON dbo.FactPayroll (DateKey) INCLUDE (DepartmentKey, GrossAmount);
GO

/* ---- Відпустки: зерно «одна відпустка» (≈ 0,9 млн) ---- */
CREATE TABLE dbo.FactVacation (
    VacationID        INT           NOT NULL,
    StartDateKey      INT           NOT NULL,
    EndDateKey        INT           NOT NULL,
    EmployeeKey       INT           NOT NULL,
    DepartmentKey     INT           NOT NULL,   -- відділ на дату початку відпустки
    PositionKey       INT           NOT NULL,
    VacationTypeKey   INT           NOT NULL,
    VacationStatus    NVARCHAR(15)  NOT NULL,
    DaysCount         SMALLINT      NOT NULL,
    LeadDays          SMALLINT      NOT NULL,   -- за скільки днів подано заяву (Derived Column)
    LoadLogID         INT           NOT NULL,
    CONSTRAINT PK_FactVacation PRIMARY KEY CLUSTERED (VacationID),
    CONSTRAINT FK_FactVacation_StartDate  FOREIGN KEY (StartDateKey)    REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactVacation_EndDate    FOREIGN KEY (EndDateKey)      REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactVacation_Employee   FOREIGN KEY (EmployeeKey)     REFERENCES dbo.DimEmployee (EmployeeKey),
    CONSTRAINT FK_FactVacation_Department FOREIGN KEY (DepartmentKey)   REFERENCES dbo.DimDepartment (DepartmentKey),
    CONSTRAINT FK_FactVacation_Position   FOREIGN KEY (PositionKey)     REFERENCES dbo.DimPosition (PositionKey),
    CONSTRAINT FK_FactVacation_Type       FOREIGN KEY (VacationTypeKey) REFERENCES dbo.DimVacationType (VacationTypeKey)
);
GO

/* ---- Кадрові рухи: зерно «подія» (прийом, переведення, підвищення,
        індексація, звільнення) (≈ 0,26 млн) ---- */
CREATE TABLE dbo.FactEmployeeMovement (
    MovementKey           BIGINT IDENTITY(1,1) NOT NULL,
    DateKey               INT           NOT NULL,
    EmployeeKey           INT           NOT NULL,
    DepartmentKey         INT           NOT NULL,
    PositionKey           INT           NOT NULL,
    TerminationReasonKey  INT           NOT NULL,
    MovementType          NVARCHAR(30)  NOT NULL,
    HeadcountChange       SMALLINT      NOT NULL,   -- +1 прийом, -1 звільнення, 0 інше
    Salary                DECIMAL(12,2) NOT NULL,
    SalaryChange          DECIMAL(12,2) NOT NULL,
    LoadLogID             INT           NOT NULL,
    CONSTRAINT PK_FactEmployeeMovement PRIMARY KEY CLUSTERED (MovementKey),
    CONSTRAINT FK_FactMovement_Date       FOREIGN KEY (DateKey)              REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactMovement_Employee   FOREIGN KEY (EmployeeKey)          REFERENCES dbo.DimEmployee (EmployeeKey),
    CONSTRAINT FK_FactMovement_Department FOREIGN KEY (DepartmentKey)        REFERENCES dbo.DimDepartment (DepartmentKey),
    CONSTRAINT FK_FactMovement_Position   FOREIGN KEY (PositionKey)          REFERENCES dbo.DimPosition (PositionKey),
    CONSTRAINT FK_FactMovement_Reason     FOREIGN KEY (TerminationReasonKey) REFERENCES dbo.DimTerminationReason (TerminationReasonKey)
);
GO

/* ---- Агрегат: фонд оплати праці «відділ × місяць» (Aggregate у SSIS) ---- */
CREATE TABLE dbo.AggPayrollDepartmentMonth (
    DateKey         INT           NOT NULL,
    DepartmentKey   INT           NOT NULL,
    AccrualCount    INT           NOT NULL,
    BaseAmount      DECIMAL(18,2) NOT NULL,
    BonusAmount     DECIMAL(18,2) NOT NULL,
    GrossAmount     DECIMAL(18,2) NOT NULL,
    CONSTRAINT PK_AggPayrollDepartmentMonth PRIMARY KEY CLUSTERED (DateKey, DepartmentKey)
);
GO

/* =====================================================================
   ПРОМІЖНІ ТАБЛИЦІ (stg)
   ===================================================================== */
CREATE TABLE stg.Holidays (
    HolidayDate  DATE          NOT NULL,
    HolidayName  NVARCHAR(100) NOT NULL
);
-- Зміни працівників, виявлені в SSIS (Lookup + Conditional Split)
CREATE TABLE stg.EmployeeChanges (
    EmployeeID       INT           NOT NULL,
    ChangeType       TINYINT       NOT NULL,   -- 1 = SCD Type 1, 2 = SCD Type 2
    PersonnelNumber  VARCHAR(10)   NOT NULL,
    FullName         NVARCHAR(160) NOT NULL,
    Gender           NVARCHAR(10)  NOT NULL,
    BirthDate        DATE          NOT NULL,
    AgeGroup         NVARCHAR(20)  NOT NULL,
    Phone            NVARCHAR(20)  NULL,
    Email            NVARCHAR(120) NULL,
    City             NVARCHAR(60)  NOT NULL,
    HireDate         DATE          NOT NULL,
    TerminationDate  DATE          NULL,
    EmployeeStatus   NVARCHAR(20)  NOT NULL
);
CREATE TABLE stg.DepartmentChanges (
    DepartmentID INT NOT NULL, DepartmentCode VARCHAR(10) NOT NULL, DepartmentName NVARCHAR(150) NOT NULL,
    DirectorateCode VARCHAR(10) NOT NULL, DirectorateName NVARCHAR(150) NOT NULL, City NVARCHAR(60) NOT NULL, IsActive BIT NOT NULL
);
CREATE TABLE stg.PositionChanges (
    PositionID INT NOT NULL, PositionName NVARCHAR(100) NOT NULL, Category NVARCHAR(20) NOT NULL,
    MinSalary DECIMAL(12,2) NOT NULL, MaxSalary DECIMAL(12,2) NOT NULL, SalaryBand NVARCHAR(30) NOT NULL
);
GO

/* =====================================================================
   АУДИТ ETL (etl)
   ===================================================================== */
CREATE TABLE etl.PackageLog (
    LogID          INT IDENTITY(1,1) NOT NULL,
    PackageName    NVARCHAR(100)     NOT NULL,
    ExecutionID    UNIQUEIDENTIFIER  NULL,      -- System::ExecutionInstanceGUID
    StartTime      DATETIME2(0)      NOT NULL CONSTRAINT DF_PackageLog_Start DEFAULT (SYSDATETIME()),
    EndTime        DATETIME2(0)      NULL,
    Status         NVARCHAR(20)      NOT NULL CONSTRAINT DF_PackageLog_Status DEFAULT (N'Виконується'),
    RowsRead       INT               NULL,
    RowsInserted   INT               NULL,
    RowsUpdated    INT               NULL,
    RowsError      INT               NULL,
    DurationSec    AS (DATEDIFF(SECOND, StartTime, EndTime)),
    CONSTRAINT PK_PackageLog PRIMARY KEY CLUSTERED (LogID)
);
-- Рядки, що не пройшли перевірку (Lookup No Match, перевірки якості)
CREATE TABLE etl.ErrorRows (
    ErrorRowID     BIGINT IDENTITY(1,1) NOT NULL,
    LogID          INT                  NOT NULL,
    PackageName    NVARCHAR(100)        NOT NULL,
    SourceTable    NVARCHAR(100)        NOT NULL,
    SourceKey      NVARCHAR(100)        NOT NULL,
    ErrorType      NVARCHAR(30)         NOT NULL,   -- «Помилка» / «Якість даних»
    ErrorMessage   NVARCHAR(400)        NOT NULL,
    ErrorTime      DATETIME2(0)         NOT NULL CONSTRAINT DF_ErrorRows_Time DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ErrorRows PRIMARY KEY CLUSTERED (ErrorRowID)
);
-- Помилки виконання (обробник подій OnError)
CREATE TABLE etl.EventLog (
    EventID        INT IDENTITY(1,1) NOT NULL,
    PackageName    NVARCHAR(100)     NOT NULL,
    SourceName     NVARCHAR(200)     NOT NULL,
    EventType      NVARCHAR(20)      NOT NULL,
    ErrorCode      INT               NULL,
    Message        NVARCHAR(MAX)     NULL,
    EventTime      DATETIME2(0)      NOT NULL CONSTRAINT DF_EventLog_Time DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_EventLog PRIMARY KEY CLUSTERED (EventID)
);
-- Водяні знаки інкрементного завантаження
CREATE TABLE etl.Watermark (
    TableName      NVARCHAR(100) NOT NULL,
    LastLoadedID   BIGINT        NOT NULL,
    LastLoadTime   DATETIME2(0)  NULL,
    CONSTRAINT PK_Watermark PRIMARY KEY CLUSTERED (TableName)
);
INSERT INTO etl.Watermark (TableName, LastLoadedID) VALUES (N'PayrollAccruals', 0), (N'Vacations', 0);
GO

/* Текстові звіти Script Task головного пакета */
CREATE TABLE etl.EtlReport (
    ReportID     INT IDENTITY(1,1) NOT NULL,
    ReportTime   DATETIME2(0)      NOT NULL CONSTRAINT DF_EtlReport_Time DEFAULT (SYSDATETIME()),
    Problems     INT               NOT NULL,
    ReportFile   NVARCHAR(400)     NULL,
    ReportText   NVARCHAR(MAX)     NOT NULL,
    CONSTRAINT PK_EtlReport PRIMARY KEY CLUSTERED (ReportID)
);
GO
/* =====================================================================
   ПРОЦЕДУРИ ETL (викликаються з Execute SQL Task)
   ===================================================================== */

/* Початок пакета: новий рядок журналу, повертає LogID */
CREATE PROCEDURE etl.usp_LogStart
    @PackageName NVARCHAR(100), @ExecutionID UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO etl.PackageLog (PackageName, ExecutionID) VALUES (@PackageName, @ExecutionID);
    SELECT CAST(SCOPE_IDENTITY() AS INT) AS LogID;
END;
GO

/* Кінець пакета: статус і кількість рядків */
CREATE PROCEDURE etl.usp_LogEnd
    @LogID INT, @Status NVARCHAR(20),
    @RowsRead INT = NULL, @RowsInserted INT = NULL, @RowsUpdated INT = NULL, @RowsError INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE etl.PackageLog
    SET EndTime = SYSDATETIME(), Status = @Status,
        RowsRead     = ISNULL(@RowsRead, RowsRead),
        RowsInserted = ISNULL(@RowsInserted, RowsInserted),
        RowsUpdated  = ISNULL(@RowsUpdated, RowsUpdated),
        RowsError    = (SELECT COUNT(*) FROM etl.ErrorRows WHERE LogID = @LogID AND ErrorType = N'Помилка')
    WHERE LogID = @LogID;
END;
GO

/* Накопичення лічильників (виклик після кожної ітерації циклу Foreach) */
CREATE PROCEDURE etl.usp_LogAddRows
    @LogID INT, @RowsRead INT, @RowsInserted INT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE etl.PackageLog
    SET RowsRead = ISNULL(RowsRead, 0) + @RowsRead,
        RowsInserted = ISNULL(RowsInserted, 0) + @RowsInserted
    WHERE LogID = @LogID;
END;
GO

/* Календар на діапазон дат (без свят — вони приходять з CSV) */
CREATE PROCEDURE etl.usp_LoadDimDate
    @DateFrom DATE, @DateTo DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET DATEFIRST 1;
    WITH n AS (
        SELECT TOP (DATEDIFF(DAY, @DateFrom, @DateTo) + 1)
               ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
        FROM sys.all_objects a CROSS JOIN sys.all_objects b
    ), d AS (
        SELECT DATEADD(DAY, i, @DateFrom) AS Dt FROM n
    )
    INSERT INTO dbo.DimDate (DateKey, FullDate, [Year], [Quarter], QuarterName, [Month], MonthName, YearMonth,
                             DayOfMonth, DayOfWeek, DayName, WeekOfYear, IsWeekend, IsHoliday, IsWorkday)
    SELECT CONVERT(INT, CONVERT(CHAR(8), d.Dt, 112)), d.Dt, YEAR(d.Dt), DATEPART(QUARTER, d.Dt),
           CONCAT(YEAR(d.Dt), N' Q', DATEPART(QUARTER, d.Dt)),
           MONTH(d.Dt), m.MonthName,
           CONCAT(FORMAT(d.Dt, 'yyyy-MM'), N' ', m.MonthName),
           DAY(d.Dt), DATEPART(WEEKDAY, d.Dt),
           CHOOSE(DATEPART(WEEKDAY, d.Dt), N'Понеділок', N'Вівторок', N'Середа', N'Четвер', N'П''ятниця', N'Субота', N'Неділя'),
           DATEPART(ISO_WEEK, d.Dt),
           IIF(DATEPART(WEEKDAY, d.Dt) >= 6, 1, 0), 0,
           IIF(DATEPART(WEEKDAY, d.Dt) >= 6, 0, 1)
    FROM d
    CROSS APPLY (SELECT CHOOSE(MONTH(d.Dt), N'Січень', N'Лютий', N'Березень', N'Квітень', N'Травень', N'Червень',
                               N'Липень', N'Серпень', N'Вересень', N'Жовтень', N'Листопад', N'Грудень') AS MonthName) m
    WHERE NOT EXISTS (SELECT 1 FROM dbo.DimDate x WHERE x.FullDate = d.Dt);
END;
GO

/* Свята з stg.Holidays -> DimDate (SCD1-оновлення) */
CREATE PROCEDURE etl.usp_ApplyHolidays
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dd
    SET IsHoliday = 1, HolidayName = h.HolidayName, IsWorkday = 0
    FROM dbo.DimDate dd
    JOIN stg.Holidays h ON h.HolidayDate = dd.FullDate;
    SELECT @@ROWCOUNT AS UpdatedRows;
END;
GO

/* SCD для працівників: Type 1 — оновлення на місці (усі версії);
   Type 2 — закриття поточної версії і вставка нової */
CREATE PROCEDURE etl.usp_ApplyEmployeeChanges
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Today DATE = CAST(SYSDATETIME() AS DATE), @T1 INT, @T2 INT;
    BEGIN TRAN;
        UPDATE de
        SET PersonnelNumber = c.PersonnelNumber, FullName = c.FullName, Gender = c.Gender,
            BirthDate = c.BirthDate, AgeGroup = c.AgeGroup, Phone = c.Phone, Email = c.Email,
            HireDate = c.HireDate, TerminationDate = c.TerminationDate, EmployeeStatus = c.EmployeeStatus
        FROM dbo.DimEmployee de
        JOIN stg.EmployeeChanges c ON c.EmployeeID = de.EmployeeID;
        SET @T1 = @@ROWCOUNT;

        UPDATE de SET ValidTo = DATEADD(DAY, -1, @Today), IsCurrent = 0
        FROM dbo.DimEmployee de
        JOIN stg.EmployeeChanges c ON c.EmployeeID = de.EmployeeID AND c.ChangeType = 2
        WHERE de.IsCurrent = 1;
        SET @T2 = @@ROWCOUNT;

        INSERT INTO dbo.DimEmployee (EmployeeID, PersonnelNumber, FullName, Gender, BirthDate, AgeGroup, Phone, Email,
                                     City, HireDate, TerminationDate, EmployeeStatus, ValidFrom, ValidTo, IsCurrent)
        SELECT EmployeeID, PersonnelNumber, FullName, Gender, BirthDate, AgeGroup, Phone, Email,
               City, HireDate, TerminationDate, EmployeeStatus, @Today, NULL, 1
        FROM stg.EmployeeChanges WHERE ChangeType = 2;
    COMMIT;
    TRUNCATE TABLE stg.EmployeeChanges;
    SELECT @T1 AS Type1Updated, @T2 AS Type2NewVersions;
END;
GO

/* SCD1 для відділів і посад */
CREATE PROCEDURE etl.usp_ApplyDepartmentPositionChanges
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE d
    SET DepartmentCode = c.DepartmentCode, DepartmentName = c.DepartmentName, DirectorateCode = c.DirectorateCode,
        DirectorateName = c.DirectorateName, City = c.City, IsActive = c.IsActive, LoadDate = SYSDATETIME()
    FROM dbo.DimDepartment d JOIN stg.DepartmentChanges c ON c.DepartmentID = d.DepartmentID;

    UPDATE p
    SET PositionName = c.PositionName, Category = c.Category, MinSalary = c.MinSalary,
        MaxSalary = c.MaxSalary, SalaryBand = c.SalaryBand, LoadDate = SYSDATETIME()
    FROM dbo.DimPosition p JOIN stg.PositionChanges c ON c.PositionID = p.PositionID;

    TRUNCATE TABLE stg.DepartmentChanges;
    TRUNCATE TABLE stg.PositionChanges;
END;
GO

/* Звіт про останнє виконання ETL (для захисту) */
CREATE VIEW etl.vw_LastRun
AS
SELECT l.LogID, l.PackageName, l.StartTime, l.EndTime, l.DurationSec, l.Status,
       l.RowsRead, l.RowsInserted, l.RowsUpdated, l.RowsError,
       (SELECT COUNT(*) FROM etl.ErrorRows e WHERE e.LogID = l.LogID AND e.ErrorType = N'Якість даних') AS DataQualityIssues
FROM etl.PackageLog l
WHERE l.LogID IN (SELECT MAX(LogID) FROM etl.PackageLog GROUP BY PackageName);
GO
