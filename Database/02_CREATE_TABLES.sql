/* =====================================================================
   Варіант 7 «Облік кадрів»
   02_CREATE_TABLES.sql — таблиці OLTP-бази (нормалізовано до 3НФ)

   Сутності з варіанту:   Працівники, Відділи, Посади, Відпустки, Історія посад
   Допоміжні довідники:   Типи відпусток, Причини звільнення
   Додаткова таблиця:     Щомісячні нарахування окладу (PayrollAccruals).
                          Вона потрібна, бо загальні вимоги курсової — мінімум
                          500 000 записів у таблиці фактів, а відпусток за
                          варіантом лише 100 000. Нарахування окладу щомісяця
                          природно випливають з «Історії посад» (оклад × місяці
                          роботи) і дають ~1 млн рядків.
   ===================================================================== */
USE HR_OLTP;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------- Довідник: Відділи ---------- */
CREATE TABLE dbo.Departments (
    DepartmentID        INT IDENTITY(1,1)  NOT NULL,
    DepartmentCode      VARCHAR(10)        NOT NULL,   -- бізнес-ключ, напр. 'D-01-03'
    DepartmentName      NVARCHAR(150)      NOT NULL,
    ParentDepartmentID  INT                NULL,       -- ієрархія: дирекція -> відділ
    ManagerEmployeeID   INT                NULL,       -- керівник (FK додається в 03_CONSTRAINTS)
    City                NVARCHAR(60)       NOT NULL,
    CreatedDate         DATE               NOT NULL,
    IsActive            BIT                NOT NULL CONSTRAINT DF_Departments_IsActive DEFAULT (1),
    CONSTRAINT PK_Departments PRIMARY KEY CLUSTERED (DepartmentID)
);
GO

/* ---------- Довідник: Посади ---------- */
CREATE TABLE dbo.Positions (
    PositionID      INT IDENTITY(1,1)  NOT NULL,
    PositionName    NVARCHAR(100)      NOT NULL,
    Category        NVARCHAR(20)       NOT NULL,   -- Робітник / Спеціаліст / Керівник
    MinSalary       DECIMAL(12,2)      NOT NULL,   -- «вилка» окладу в цінах поточного року
    MaxSalary       DECIMAL(12,2)      NOT NULL,
    CONSTRAINT PK_Positions PRIMARY KEY CLUSTERED (PositionID)
);
GO

/* ---------- Довідник: Типи відпусток ---------- */
CREATE TABLE dbo.VacationTypes (
    VacationTypeID  TINYINT            NOT NULL,
    TypeName        NVARCHAR(60)       NOT NULL,
    IsPaid          BIT                NOT NULL,
    MaxDaysPerYear  SMALLINT           NULL,       -- NULL = без ліміту
    CONSTRAINT PK_VacationTypes PRIMARY KEY CLUSTERED (VacationTypeID)
);
GO

/* ---------- Довідник: Причини звільнення ---------- */
CREATE TABLE dbo.TerminationReasons (
    TerminationReasonID TINYINT        NOT NULL,
    ReasonName          NVARCHAR(80)   NOT NULL,
    IsVoluntary         BIT            NOT NULL,   -- добровільне / з ініціативи роботодавця
    CONSTRAINT PK_TerminationReasons PRIMARY KEY CLUSTERED (TerminationReasonID)
);
GO

/* ---------- Основна сутність: Працівники ---------- */
CREATE TABLE dbo.Employees (
    EmployeeID          INT IDENTITY(1,1)  NOT NULL,
    PersonnelNumber     VARCHAR(10)        NOT NULL,   -- табельний номер (бізнес-ключ)
    LastName            NVARCHAR(50)       NOT NULL,
    FirstName           NVARCHAR(50)       NOT NULL,
    MiddleName          NVARCHAR(50)       NULL,       -- по батькові
    Gender              CHAR(1)            NOT NULL,   -- 'M' / 'F'
    BirthDate           DATE               NOT NULL,
    Phone               VARCHAR(25)        NULL,
    Email               VARCHAR(120)       NULL,
    City                NVARCHAR(60)       NULL,
    HireDate            DATE               NOT NULL,
    TerminationDate     DATE               NULL,       -- NULL = працює зараз
    TerminationReasonID TINYINT            NULL,
    -- Поточні значення (копія останнього рядка PositionHistory — денормалізація
    -- для швидких запитів «хто зараз де працює»; синхронізується тригером)
    DepartmentID        INT                NOT NULL,
    PositionID          INT                NOT NULL,
    Salary              DECIMAL(12,2)      NOT NULL,
    CONSTRAINT PK_Employees PRIMARY KEY CLUSTERED (EmployeeID)
);
GO

/* ---------- Історія посад (переміщення, підвищення, зміни окладу) ---------- */
CREATE TABLE dbo.PositionHistory (
    HistoryID       INT IDENTITY(1,1)  NOT NULL,
    EmployeeID      INT                NOT NULL,
    DepartmentID    INT                NOT NULL,
    PositionID      INT                NOT NULL,
    Salary          DECIMAL(12,2)      NOT NULL,
    StartDate       DATE               NOT NULL,
    EndDate         DATE               NULL,       -- NULL = поточний запис
    ChangeReason    NVARCHAR(30)       NOT NULL,   -- Прийом / Переведення / Підвищення / Індексація окладу
    CONSTRAINT PK_PositionHistory PRIMARY KEY CLUSTERED (HistoryID)
);
GO

/* ---------- Відпустки ---------- */
CREATE TABLE dbo.Vacations (
    VacationID      INT IDENTITY(1,1)  NOT NULL,
    EmployeeID      INT                NOT NULL,
    VacationTypeID  TINYINT            NOT NULL,
    StartDate       DATE               NOT NULL,
    EndDate         DATE               NOT NULL,
    DaysCount       AS (DATEDIFF(DAY, StartDate, EndDate) + 1) PERSISTED,  -- обчислюване поле
    Status          NVARCHAR(15)       NOT NULL,   -- Заплановано / Затверджено / Використано / Скасовано
    RequestDate     DATE               NOT NULL,
    CONSTRAINT PK_Vacations PRIMARY KEY CLUSTERED (VacationID)
);
GO

/* ---------- Щомісячні нарахування окладу (основна «велика» таблиця) ---------- */
CREATE TABLE dbo.PayrollAccruals (
    AccrualID       BIGINT IDENTITY(1,1) NOT NULL,
    EmployeeID      INT                  NOT NULL,
    PeriodStart     DATE                 NOT NULL,  -- перше число місяця
    DepartmentID    INT                  NOT NULL,  -- відділ на момент нарахування
    PositionID      INT                  NOT NULL,
    WorkedDays      TINYINT              NOT NULL,  -- календарні дні роботи в місяці
    BaseAmount      DECIMAL(12,2)        NOT NULL,  -- оклад пропорційно відпрацьованим дням
    BonusAmount     DECIMAL(12,2)        NOT NULL CONSTRAINT DF_Payroll_Bonus DEFAULT (0),
    GrossAmount     AS (BaseAmount + BonusAmount) PERSISTED,
    CONSTRAINT PK_PayrollAccruals PRIMARY KEY CLUSTERED (AccrualID)
);
GO
