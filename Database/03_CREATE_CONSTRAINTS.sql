/* =====================================================================
   Варіант 7 «Облік кадрів»
   03_CREATE_CONSTRAINTS.sql — обмеження цілісності (UNIQUE, CHECK, FOREIGN KEY)
   ===================================================================== */
USE HR_OLTP;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ===================== UNIQUE ===================== */
ALTER TABLE dbo.Departments   ADD CONSTRAINT UQ_Departments_Code      UNIQUE (DepartmentCode);
ALTER TABLE dbo.Departments   ADD CONSTRAINT UQ_Departments_Name      UNIQUE (DepartmentName);
ALTER TABLE dbo.Positions     ADD CONSTRAINT UQ_Positions_Name        UNIQUE (PositionName);
ALTER TABLE dbo.VacationTypes ADD CONSTRAINT UQ_VacationTypes_Name    UNIQUE (TypeName);
ALTER TABLE dbo.Employees     ADD CONSTRAINT UQ_Employees_Personnel   UNIQUE (PersonnelNumber);
-- Один працівник — одне нарахування за місяць
ALTER TABLE dbo.PayrollAccruals ADD CONSTRAINT UQ_Payroll_Employee_Period UNIQUE (EmployeeID, PeriodStart);
GO

/* ===================== CHECK ===================== */
ALTER TABLE dbo.Positions ADD
    CONSTRAINT CK_Positions_Category  CHECK (Category IN (N'Робітник', N'Спеціаліст', N'Керівник')),
    CONSTRAINT CK_Positions_Salary    CHECK (MinSalary > 0 AND MinSalary <= MaxSalary);

ALTER TABLE dbo.VacationTypes ADD
    CONSTRAINT CK_VacationTypes_MaxDays CHECK (MaxDaysPerYear IS NULL OR MaxDaysPerYear > 0);

ALTER TABLE dbo.Departments ADD
    CONSTRAINT CK_Departments_NotOwnParent CHECK (ParentDepartmentID IS NULL OR ParentDepartmentID <> DepartmentID);

ALTER TABLE dbo.Employees ADD
    CONSTRAINT CK_Employees_Gender        CHECK (Gender IN ('M', 'F')),
    -- на момент прийому працівнику не менше 16 років (КЗпП України, ст. 188)
    CONSTRAINT CK_Employees_AgeAtHire     CHECK (HireDate >= DATEADD(YEAR, 16, BirthDate)),
    CONSTRAINT CK_Employees_Termination   CHECK (TerminationDate IS NULL OR TerminationDate >= HireDate),
    -- причина звільнення є тоді й лише тоді, коли є дата звільнення
    CONSTRAINT CK_Employees_TermReason    CHECK ((TerminationDate IS NULL AND TerminationReasonID IS NULL)
                                              OR (TerminationDate IS NOT NULL AND TerminationReasonID IS NOT NULL)),
    CONSTRAINT CK_Employees_Salary        CHECK (Salary > 0),
    CONSTRAINT CK_Employees_Email         CHECK (Email IS NULL OR Email LIKE '%_@_%._%');

ALTER TABLE dbo.PositionHistory ADD
    CONSTRAINT CK_PositionHistory_Dates   CHECK (EndDate IS NULL OR EndDate >= StartDate),
    CONSTRAINT CK_PositionHistory_Salary  CHECK (Salary > 0),
    CONSTRAINT CK_PositionHistory_Reason  CHECK (ChangeReason IN (N'Прийом', N'Переведення', N'Підвищення', N'Індексація окладу'));

ALTER TABLE dbo.Vacations ADD
    CONSTRAINT CK_Vacations_Dates         CHECK (EndDate >= StartDate),
    CONSTRAINT CK_Vacations_MaxLength     CHECK (DATEDIFF(DAY, StartDate, EndDate) < 140),  -- найдовша (декретна) ~126 днів
    CONSTRAINT CK_Vacations_Status        CHECK (Status IN (N'Заплановано', N'Затверджено', N'Використано', N'Скасовано')),
    CONSTRAINT CK_Vacations_Request       CHECK (RequestDate <= StartDate);

ALTER TABLE dbo.PayrollAccruals ADD
    CONSTRAINT CK_Payroll_PeriodStart     CHECK (DAY(PeriodStart) = 1),
    CONSTRAINT CK_Payroll_WorkedDays      CHECK (WorkedDays BETWEEN 1 AND 31),
    CONSTRAINT CK_Payroll_Amounts         CHECK (BaseAmount >= 0 AND BonusAmount >= 0);
GO

/* ===================== FOREIGN KEY ===================== */
ALTER TABLE dbo.Departments ADD
    CONSTRAINT FK_Departments_Parent  FOREIGN KEY (ParentDepartmentID) REFERENCES dbo.Departments (DepartmentID),
    CONSTRAINT FK_Departments_Manager FOREIGN KEY (ManagerEmployeeID)  REFERENCES dbo.Employees (EmployeeID);

ALTER TABLE dbo.Employees ADD
    CONSTRAINT FK_Employees_Department FOREIGN KEY (DepartmentID)        REFERENCES dbo.Departments (DepartmentID),
    CONSTRAINT FK_Employees_Position   FOREIGN KEY (PositionID)          REFERENCES dbo.Positions (PositionID),
    CONSTRAINT FK_Employees_TermReason FOREIGN KEY (TerminationReasonID) REFERENCES dbo.TerminationReasons (TerminationReasonID);

ALTER TABLE dbo.PositionHistory ADD
    CONSTRAINT FK_PositionHistory_Employee   FOREIGN KEY (EmployeeID)   REFERENCES dbo.Employees (EmployeeID) ON DELETE CASCADE,
    CONSTRAINT FK_PositionHistory_Department FOREIGN KEY (DepartmentID) REFERENCES dbo.Departments (DepartmentID),
    CONSTRAINT FK_PositionHistory_Position   FOREIGN KEY (PositionID)   REFERENCES dbo.Positions (PositionID);

ALTER TABLE dbo.Vacations ADD
    CONSTRAINT FK_Vacations_Employee FOREIGN KEY (EmployeeID)     REFERENCES dbo.Employees (EmployeeID) ON DELETE CASCADE,
    CONSTRAINT FK_Vacations_Type     FOREIGN KEY (VacationTypeID) REFERENCES dbo.VacationTypes (VacationTypeID);

ALTER TABLE dbo.PayrollAccruals ADD
    CONSTRAINT FK_Payroll_Employee   FOREIGN KEY (EmployeeID)   REFERENCES dbo.Employees (EmployeeID) ON DELETE CASCADE,
    CONSTRAINT FK_Payroll_Department FOREIGN KEY (DepartmentID) REFERENCES dbo.Departments (DepartmentID),
    CONSTRAINT FK_Payroll_Position   FOREIGN KEY (PositionID)   REFERENCES dbo.Positions (PositionID);
GO

/* ===================== ІНДЕКСИ =====================
   Кластерні індекси вже є на первинних ключах.
   Некластерні — під зовнішні ключі та під запити обов'язкових звітів. */

-- Звіт 1 «Список працівників відділу»: пошук за відділом, тільки ті, що працюють
CREATE NONCLUSTERED INDEX IX_Employees_Department
    ON dbo.Employees (DepartmentID, TerminationDate)
    INCLUDE (LastName, FirstName, MiddleName, PositionID, Salary, HireDate);

CREATE NONCLUSTERED INDEX IX_Employees_Position ON dbo.Employees (PositionID);

-- Звіт 5 «Аналіз плинності кадрів»: прийоми та звільнення за період
CREATE NONCLUSTERED INDEX IX_Employees_HireDate        ON dbo.Employees (HireDate)        INCLUDE (DepartmentID);
CREATE NONCLUSTERED INDEX IX_Employees_TerminationDate ON dbo.Employees (TerminationDate) INCLUDE (DepartmentID, TerminationReasonID)
    WHERE TerminationDate IS NOT NULL;   -- фільтрований індекс: лише звільнені

-- Пошук за прізвищем (довідка працівника)
CREATE NONCLUSTERED INDEX IX_Employees_Name ON dbo.Employees (LastName, FirstName);

-- Звіт 3 «Довідка про посаду та оклад»: історія одного працівника за датою
CREATE NONCLUSTERED INDEX IX_PositionHistory_Employee
    ON dbo.PositionHistory (EmployeeID, StartDate)
    INCLUDE (EndDate, DepartmentID, PositionID, Salary, ChangeReason);
CREATE NONCLUSTERED INDEX IX_PositionHistory_Department ON dbo.PositionHistory (DepartmentID);
CREATE NONCLUSTERED INDEX IX_PositionHistory_Position   ON dbo.PositionHistory (PositionID);

-- Звіт 2 «Використання відпусток з підсумками»
CREATE NONCLUSTERED INDEX IX_Vacations_Employee
    ON dbo.Vacations (EmployeeID, StartDate)
    INCLUDE (EndDate, VacationTypeID, Status, DaysCount);
CREATE NONCLUSTERED INDEX IX_Vacations_StartDate
    ON dbo.Vacations (StartDate)
    INCLUDE (EmployeeID, VacationTypeID, Status, DaysCount);

-- Нарахування: аналітика за періодом і відділом
CREATE NONCLUSTERED INDEX IX_Payroll_Period
    ON dbo.PayrollAccruals (PeriodStart, DepartmentID)
    INCLUDE (PositionID, BaseAmount, BonusAmount);
CREATE NONCLUSTERED INDEX IX_Payroll_Position ON dbo.PayrollAccruals (PositionID);
GO

-- Відділи: ієрархія та керівник
CREATE NONCLUSTERED INDEX IX_Departments_Parent  ON dbo.Departments (ParentDepartmentID);
CREATE NONCLUSTERED INDEX IX_Departments_Manager ON dbo.Departments (ManagerEmployeeID);
GO
