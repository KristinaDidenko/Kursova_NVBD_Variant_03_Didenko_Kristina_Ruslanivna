/* =====================================================================
   Варіант 7 «Облік кадрів»
   04_CREATE_TRIGGERS.sql — тригери для складних бізнес-правил,
   які не можна виразити через CHECK / FOREIGN KEY.

   Бізнес-правила:
   БП-1  Відпустки одного працівника не можуть перетинатися в часі.
   БП-2  Відпустка має бути в межах періоду роботи (після прийому, до звільнення).
   БП-3  Сумарна кількість днів відпустки певного типу за рік не більша за ліміт типу.
   БП-4  Оклад працівника, що працює, має бути в «вилці» окладу його посади.
   БП-5  Будь-яка зміна відділу / посади / окладу автоматично записується в «Історію посад».
   БП-6  При звільненні закривається поточний запис історії, а якщо працівник
         був керівником відділу — посада керівника звільняється.
   БП-7  Керівником відділу може бути лише працівник цього відділу, що працює.
   ===================================================================== */
USE HR_OLTP;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------- БП-1, БП-2, БП-3: перевірка відпусток ---------- */
CREATE OR ALTER TRIGGER dbo.trg_Vacations_Validate
ON dbo.Vacations
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;

    -- БП-1: перетин з іншою (не скасованою) відпусткою того ж працівника
    IF EXISTS (
        SELECT 1
        FROM inserted i
        JOIN dbo.Vacations v
          ON v.EmployeeID = i.EmployeeID
         AND v.VacationID <> i.VacationID
         AND v.Status <> N'Скасовано'
         AND v.StartDate <= i.EndDate
         AND v.EndDate   >= i.StartDate
        WHERE i.Status <> N'Скасовано'
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50001, N'Відпустка перетинається з іншою відпусткою цього працівника.', 1;
    END

    -- БП-2: відпустка в межах періоду роботи
    IF EXISTS (
        SELECT 1
        FROM inserted i
        JOIN dbo.Employees e ON e.EmployeeID = i.EmployeeID
        WHERE i.Status <> N'Скасовано'
          AND (i.StartDate < e.HireDate
               OR (e.TerminationDate IS NOT NULL AND i.EndDate > e.TerminationDate))
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50002, N'Відпустка виходить за межі періоду роботи працівника.', 1;
    END

    -- БП-3: річний ліміт днів для типу відпустки (рік рахуємо за датою початку)
    IF EXISTS (
        SELECT 1
        FROM (SELECT DISTINCT EmployeeID, VacationTypeID, YEAR(StartDate) AS Y
              FROM inserted WHERE Status <> N'Скасовано') k
        JOIN dbo.VacationTypes t ON t.VacationTypeID = k.VacationTypeID
        CROSS APPLY (
            SELECT SUM(v.DaysCount) AS UsedDays
            FROM dbo.Vacations v
            WHERE v.EmployeeID = k.EmployeeID
              AND v.VacationTypeID = k.VacationTypeID
              AND v.Status <> N'Скасовано'
              AND v.StartDate >= DATEFROMPARTS(k.Y, 1, 1)
              AND v.StartDate <  DATEFROMPARTS(k.Y + 1, 1, 1)
        ) u
        WHERE t.MaxDaysPerYear IS NOT NULL
          AND u.UsedDays > t.MaxDaysPerYear
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50003, N'Перевищено річний ліміт днів для цього типу відпустки.', 1;
    END
END;
GO

/* ---------- БП-4: оклад у «вилці» посади ---------- */
CREATE OR ALTER TRIGGER dbo.trg_Employees_SalaryRange
ON dbo.Employees
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT (UPDATE(Salary) OR UPDATE(PositionID)) RETURN;

    IF EXISTS (
        SELECT 1
        FROM inserted i
        JOIN dbo.Positions p ON p.PositionID = i.PositionID
        WHERE i.TerminationDate IS NULL
          AND (i.Salary < p.MinSalary OR i.Salary > p.MaxSalary)
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50004, N'Оклад не відповідає діапазону окладів для цієї посади.', 1;
    END
END;
GO

/* ---------- БП-5, БП-6: автоматичне ведення історії посад ---------- */
CREATE OR ALTER TRIGGER dbo.trg_Employees_History
ON dbo.Employees
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Today DATE = CAST(GETDATE() AS DATE);

    /* Прийом на роботу: перший запис історії з датою прийому */
    IF NOT EXISTS (SELECT 1 FROM deleted)
    BEGIN
        INSERT INTO dbo.PositionHistory (EmployeeID, DepartmentID, PositionID, Salary, StartDate, EndDate, ChangeReason)
        SELECT i.EmployeeID, i.DepartmentID, i.PositionID, i.Salary, i.HireDate, i.TerminationDate, N'Прийом'
        FROM inserted i;
        RETURN;
    END

    /* Зміна відділу / посади / окладу */
    IF UPDATE(DepartmentID) OR UPDATE(PositionID) OR UPDATE(Salary)
    BEGIN
        -- рядки, де щось справді змінилося
        DECLARE @Changed TABLE (
            EmployeeID INT PRIMARY KEY, NewDept INT, NewPos INT, NewSalary DECIMAL(12,2), Reason NVARCHAR(30));

        INSERT INTO @Changed
        SELECT i.EmployeeID, i.DepartmentID, i.PositionID, i.Salary,
               CASE
                   WHEN i.PositionID <> d.PositionID AND pn.MaxSalary > po.MaxSalary THEN N'Підвищення'
                   WHEN i.PositionID <> d.PositionID OR i.DepartmentID <> d.DepartmentID THEN N'Переведення'
                   ELSE N'Індексація окладу'
               END
        FROM inserted i
        JOIN deleted d       ON d.EmployeeID = i.EmployeeID
        JOIN dbo.Positions pn ON pn.PositionID = i.PositionID
        JOIN dbo.Positions po ON po.PositionID = d.PositionID
        WHERE i.TerminationDate IS NULL
          AND (i.DepartmentID <> d.DepartmentID OR i.PositionID <> d.PositionID OR i.Salary <> d.Salary);

        -- якщо поточний запис почався сьогодні — просто виправляємо його
        UPDATE h
           SET DepartmentID = c.NewDept, PositionID = c.NewPos, Salary = c.NewSalary
        FROM dbo.PositionHistory h
        JOIN @Changed c ON c.EmployeeID = h.EmployeeID
        WHERE h.EndDate IS NULL AND h.StartDate = @Today;

        -- інакше закриваємо поточний запис учорашньою датою і відкриваємо новий
        UPDATE h
           SET EndDate = DATEADD(DAY, -1, @Today)
        FROM dbo.PositionHistory h
        JOIN @Changed c ON c.EmployeeID = h.EmployeeID
        WHERE h.EndDate IS NULL AND h.StartDate < @Today;

        INSERT INTO dbo.PositionHistory (EmployeeID, DepartmentID, PositionID, Salary, StartDate, EndDate, ChangeReason)
        SELECT c.EmployeeID, c.NewDept, c.NewPos, c.NewSalary, @Today, NULL, c.Reason
        FROM @Changed c
        WHERE NOT EXISTS (SELECT 1 FROM dbo.PositionHistory h
                          WHERE h.EmployeeID = c.EmployeeID AND h.EndDate IS NULL);
    END

    /* Звільнення */
    IF UPDATE(TerminationDate)
    BEGIN
        UPDATE h
           SET EndDate = i.TerminationDate
        FROM dbo.PositionHistory h
        JOIN inserted i ON i.EmployeeID = h.EmployeeID
        JOIN deleted  d ON d.EmployeeID = i.EmployeeID
        WHERE d.TerminationDate IS NULL
          AND i.TerminationDate IS NOT NULL
          AND h.EndDate IS NULL;

        -- звільнений керівник більше не керує відділом
        UPDATE dep
           SET ManagerEmployeeID = NULL
        FROM dbo.Departments dep
        JOIN inserted i ON i.EmployeeID = dep.ManagerEmployeeID
        WHERE i.TerminationDate IS NOT NULL;
    END
END;
GO

/* ---------- БП-7: керівник відділу — працівник цього відділу ---------- */
CREATE OR ALTER TRIGGER dbo.trg_Departments_Manager
ON dbo.Departments
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT UPDATE(ManagerEmployeeID) RETURN;

    IF EXISTS (
        SELECT 1
        FROM inserted i
        JOIN dbo.Employees e ON e.EmployeeID = i.ManagerEmployeeID
        WHERE e.DepartmentID <> i.DepartmentID
           OR e.TerminationDate IS NOT NULL
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50005, N'Керівником може бути лише працівник цього відділу, який не звільнений.', 1;
    END
END;
GO
