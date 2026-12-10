/* =====================================================================
   Варіант 7 «Облік кадрів»
   DataGeneration/01_GENERATE_DATA.sql — генерація даних власним T-SQL-скриптом

   Що генерується (період 01.01.2006 – 31.12.2025, тобто 20 років):
     • довідники: 6 дирекцій + 31 відділ, 30 посад, 6 типів відпусток, 7 причин звільнення
     • 100 000 працівників (одночасно працюють 13 000 у 2006 р. → 30 500 у 2025 р.)
     • ≈ 190 000 записів історії посад (прийом, переведення, підвищення, індексація)
     • ≈ 940 000 відпусток
     • ≈ 5 900 000 щомісячних нарахувань окладу
     Разом ≈ 7,1 млн записів; у довідникових таблицях (працівники + історія) ≈ 290 000.

   Реалістичність:
     • українські ПІБ з правильним по батькові для чоловіків і жінок;
     • вік при прийомі 18–58 років, вихід на пенсію в 65;
     • плинність: частина звільняється за 1–2 роки, частина працює 10+ років;
     • оклад залежить від посади, «рівня» працівника та року (індексація ~12 % на рік);
     • відпустка: 24 дні на рік (одна або дві частини), перша — не раніше ніж через 6 міс.;
     • річна премія в грудні, іноді квартальні премії.

   Навмисно «брудні» дані для етапу ETL (очищення в SSIS):
     • ~10 % телефонів у різних форматах або порожні;
     • ~4 % e-mail у ВЕРХНЬОМУ регістрі, ~4 % порожні;
     • ~4 % міст з зайвими пробілами, малою літерою або з префіксом «м.».

   Час виконання: ≈ 13 хвилин (SQL Server 2022 Developer, ноутбук). Скрипт можна запускати повторно — дані перестворюються.
   ===================================================================== */
USE HR_OLTP;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
SET NOCOUNT ON;
GO

/* ---------- 0. Очищення таблиць і вимкнення тригерів на час генерації ---------- */
-- Тригери перевіряють кожну операцію окремо і самі ведуть історію;
-- при масовій генерації історію будуємо самі, тому тригери тимчасово вимикаємо.
DISABLE TRIGGER ALL ON dbo.Employees;
DISABLE TRIGGER ALL ON dbo.Vacations;
DISABLE TRIGGER ALL ON dbo.Departments;

UPDATE dbo.Departments SET ManagerEmployeeID = NULL;
TRUNCATE TABLE dbo.PayrollAccruals;
TRUNCATE TABLE dbo.Vacations;
TRUNCATE TABLE dbo.PositionHistory;
DELETE FROM dbo.Employees;
-- RESEED лише якщо в таблиці вже були рядки (інакше нумерація почнеться з 0)
IF EXISTS (SELECT 1 FROM dbo.Departments)
BEGIN
    DELETE FROM dbo.Departments;
    DBCC CHECKIDENT ('dbo.Departments', RESEED, 0) WITH NO_INFOMSGS;
END
IF EXISTS (SELECT 1 FROM dbo.Positions)
BEGIN
    DELETE FROM dbo.Positions;
    DBCC CHECKIDENT ('dbo.Positions', RESEED, 0) WITH NO_INFOMSGS;
END
DELETE FROM dbo.VacationTypes;
DELETE FROM dbo.TerminationReasons;
GO

/* ---------- 1. Довідники ---------- */
INSERT INTO dbo.VacationTypes (VacationTypeID, TypeName, IsPaid, MaxDaysPerYear) VALUES
 (1, N'Щорічна основна',                    1, 24),
 (2, N'Щорічна додаткова',                  1, 7),
 (3, N'Навчальна',                          1, 30),
 (4, N'Без збереження заробітної плати',    0, 15),
 (5, N'Лікарняний',                         1, NULL),
 (6, N'У зв''язку з вагітністю та пологами', 1, 126);

INSERT INTO dbo.TerminationReasons (TerminationReasonID, ReasonName, IsVoluntary) VALUES
 (1, N'За власним бажанням',                     1),
 (2, N'За угодою сторін',                        1),
 (3, N'Закінчення строку трудового договору',    0),
 (4, N'Скорочення штату',                        0),
 (5, N'Вихід на пенсію',                         1),
 (6, N'Порушення трудової дисципліни',           0),
 (7, N'Переведення до іншої організації',        1);

-- Оклади — у гривнях у цінах 2025 року
INSERT INTO dbo.Positions (PositionName, Category, MinSalary, MaxSalary) VALUES
 (N'Прибиральник',                 N'Робітник',    8000,  10000),
 (N'Охоронець',                    N'Робітник',   10000,  14000),
 (N'Водій',                        N'Робітник',   14000,  20000),
 (N'Кур''єр',                      N'Робітник',   10000,  14000),
 (N'Комірник',                     N'Робітник',   13000,  18000),
 (N'Оператор виробничої лінії',    N'Робітник',   15000,  22000),
 (N'Технік',                       N'Робітник',   15000,  22000),
 (N'Діловод',                      N'Спеціаліст', 12000,  16000),
 (N'Секретар',                     N'Спеціаліст', 12000,  16000),
 (N'Бухгалтер',                    N'Спеціаліст', 18000,  28000),
 (N'Економіст',                    N'Спеціаліст', 18000,  30000),
 (N'Менеджер з персоналу',         N'Спеціаліст', 18000,  30000),
 (N'Юрисконсульт',                 N'Спеціаліст', 25000,  40000),
 (N'Маркетолог',                   N'Спеціаліст', 20000,  35000),
 (N'Менеджер з продажу',           N'Спеціаліст', 16000,  30000),
 (N'Програміст',                   N'Спеціаліст', 35000,  80000),
 (N'Тестувальник ПЗ',              N'Спеціаліст', 25000,  50000),
 (N'Системний адміністратор',      N'Спеціаліст', 25000,  45000),
 (N'Аналітик даних',               N'Спеціаліст', 35000,  65000),
 (N'Інженер',                      N'Спеціаліст', 22000,  38000),
 (N'Логіст',                       N'Спеціаліст', 18000,  28000),
 (N'Фахівець з закупівель',        N'Спеціаліст', 18000,  30000),
 (N'Оператор call-центру',         N'Спеціаліст', 13000,  18000),
 (N'Фахівець з безпеки',           N'Спеціаліст', 20000,  32000),
 (N'Керівник групи',               N'Керівник',   40000,  60000),
 (N'Начальник відділу',            N'Керівник',   50000,  80000),
 (N'Головний бухгалтер',           N'Керівник',   60000,  90000),
 (N'Заступник директора',          N'Керівник',   70000, 100000),
 (N'Директор дирекції',            N'Керівник',   90000, 150000),
 (N'Майстер виробничої дільниці',  N'Керівник',   30000,  45000);

-- Дирекції (верхній рівень ієрархії)
INSERT INTO dbo.Departments (DepartmentCode, DepartmentName, ParentDepartmentID, City, CreatedDate) VALUES
 ('D-01', N'Фінансова дирекція',         NULL, N'Київ',    '2006-01-01'),
 ('D-02', N'Дирекція з персоналу',       NULL, N'Київ',    '2006-01-01'),
 ('D-03', N'ІТ-дирекція',                NULL, N'Львів',   '2006-01-01'),
 ('D-04', N'Комерційна дирекція',        NULL, N'Київ',    '2006-01-01'),
 ('D-05', N'Операційна дирекція',        NULL, N'Дніпро',  '2006-01-01'),
 ('D-06', N'Адміністративна дирекція',   NULL, N'Харків',  '2006-01-01');

-- Відділи (другий рівень). Weight — відносна чисельність відділу.
-- COLLATE DATABASE_DEFAULT: тимчасові таблиці живуть у tempdb з іншим сортуванням
CREATE TABLE #DeptSrc (Code VARCHAR(10) COLLATE DATABASE_DEFAULT, Name NVARCHAR(150) COLLATE DATABASE_DEFAULT,
                       ParentCode VARCHAR(10) COLLATE DATABASE_DEFAULT, Weight INT);
INSERT INTO #DeptSrc VALUES
 ('D-01-01', N'Відділ бухгалтерського обліку',        'D-01', 8),
 ('D-01-02', N'Відділ фінансового планування',         'D-01', 4),
 ('D-01-03', N'Відділ податкового обліку',             'D-01', 3),
 ('D-01-04', N'Казначейство',                          'D-01', 3),
 ('D-01-05', N'Відділ закупівель',                     'D-01', 5),
 ('D-02-01', N'Відділ кадрів',                         'D-02', 4),
 ('D-02-02', N'Відділ навчання та розвитку',           'D-02', 2),
 ('D-02-03', N'Відділ оплати праці',                   'D-02', 3),
 ('D-02-04', N'Відділ підбору персоналу',              'D-02', 3),
 ('D-03-01', N'Відділ розробки програмного забезпечення','D-03', 10),
 ('D-03-02', N'Відділ тестування',                     'D-03', 5),
 ('D-03-03', N'Відділ ІТ-інфраструктури',              'D-03', 4),
 ('D-03-04', N'Відділ аналітики даних',                'D-03', 4),
 ('D-03-05', N'Служба технічної підтримки',            'D-03', 6),
 ('D-03-06', N'Відділ інформаційної безпеки',          'D-03', 2),
 ('D-04-01', N'Відділ продажів',                       'D-04', 12),
 ('D-04-02', N'Відділ маркетингу',                     'D-04', 5),
 ('D-04-03', N'Відділ роботи з ключовими клієнтами',   'D-04', 4),
 ('D-04-04', N'Відділ електронної комерції',           'D-04', 4),
 ('D-04-05', N'Відділ обслуговування клієнтів',        'D-04', 9),
 ('D-05-01', N'Складське господарство',                'D-05', 10),
 ('D-05-02', N'Відділ логістики',                      'D-05', 5),
 ('D-05-03', N'Транспортний відділ',                   'D-05', 8),
 ('D-05-04', N'Відділ контролю якості',                'D-05', 4),
 ('D-05-05', N'Виробничий цех № 1',                    'D-05', 14),
 ('D-05-06', N'Виробничий цех № 2',                    'D-05', 12),
 ('D-06-01', N'Юридичний відділ',                      'D-06', 3),
 ('D-06-02', N'Канцелярія',                            'D-06', 3),
 ('D-06-03', N'Господарський відділ',                  'D-06', 6),
 ('D-06-04', N'Служба безпеки',                        'D-06', 5),
 ('D-06-05', N'Відділ документообігу',                 'D-06', 3);

INSERT INTO dbo.Departments (DepartmentCode, DepartmentName, ParentDepartmentID, City, CreatedDate)
SELECT s.Code, s.Name, p.DepartmentID, p.City, '2006-01-01'
FROM #DeptSrc s
JOIN dbo.Departments p ON p.DepartmentCode = s.ParentCode
ORDER BY s.Code;
GO

/* ---------- 2. Допоміжні таблиці для генерації ---------- */
-- Ваги відділів (дирекції мають невеликий апарат: директор, заступник, секретар)
CREATE TABLE #DeptW (DepartmentID INT PRIMARY KEY, PoolCode VARCHAR(10), WFrom INT, WTo INT);
WITH w AS (
    SELECT d.DepartmentID,
           CASE WHEN d.ParentDepartmentID IS NULL THEN 'TOP' ELSE LEFT(d.DepartmentCode, 4) END AS PoolCode,
           ISNULL(s.Weight, 1) AS Weight
    FROM dbo.Departments d
    LEFT JOIN #DeptSrc s ON s.Code = d.DepartmentCode
)
INSERT INTO #DeptW
SELECT DepartmentID, PoolCode,
       SUM(Weight) OVER (ORDER BY DepartmentID) - Weight,
       SUM(Weight) OVER (ORDER BY DepartmentID)
FROM w;

-- Які посади є в кожній дирекції (з вагами)
CREATE TABLE #PoolSrc (PoolCode VARCHAR(10) COLLATE DATABASE_DEFAULT, PositionName NVARCHAR(100) COLLATE DATABASE_DEFAULT, Weight INT);
INSERT INTO #PoolSrc VALUES
 ('TOP',  N'Директор дирекції', 2), ('TOP', N'Заступник директора', 3), ('TOP', N'Секретар', 3), ('TOP', N'Економіст', 2),
 ('D-01', N'Бухгалтер', 10), ('D-01', N'Економіст', 8), ('D-01', N'Фахівець з закупівель', 4), ('D-01', N'Діловод', 2),
 ('D-01', N'Головний бухгалтер', 1), ('D-01', N'Начальник відділу', 1), ('D-01', N'Керівник групи', 2),
 ('D-02', N'Менеджер з персоналу', 10), ('D-02', N'Діловод', 3), ('D-02', N'Бухгалтер', 3), ('D-02', N'Економіст', 2),
 ('D-02', N'Начальник відділу', 1), ('D-02', N'Керівник групи', 1),
 ('D-03', N'Програміст', 12), ('D-03', N'Тестувальник ПЗ', 6), ('D-03', N'Системний адміністратор', 4),
 ('D-03', N'Аналітик даних', 4), ('D-03', N'Технік', 3), ('D-03', N'Оператор call-центру', 3),
 ('D-03', N'Начальник відділу', 1), ('D-03', N'Керівник групи', 2),
 ('D-04', N'Менеджер з продажу', 12), ('D-04', N'Маркетолог', 5), ('D-04', N'Оператор call-центру', 6),
 ('D-04', N'Економіст', 1), ('D-04', N'Начальник відділу', 1), ('D-04', N'Керівник групи', 2),
 ('D-05', N'Оператор виробничої лінії', 14), ('D-05', N'Комірник', 6), ('D-05', N'Водій', 6), ('D-05', N'Логіст', 3),
 ('D-05', N'Інженер', 4), ('D-05', N'Технік', 4), ('D-05', N'Кур''єр', 2), ('D-05', N'Майстер виробничої дільниці', 2),
 ('D-05', N'Начальник відділу', 1),
 ('D-06', N'Юрисконсульт', 3), ('D-06', N'Діловод', 4), ('D-06', N'Охоронець', 6), ('D-06', N'Прибиральник', 5),
 ('D-06', N'Фахівець з безпеки', 2), ('D-06', N'Секретар', 1), ('D-06', N'Начальник відділу', 1);

CREATE TABLE #Pool (PoolCode VARCHAR(10), PositionID INT, WFrom INT, WTo INT, PoolTotal INT);
WITH p AS (
    SELECT s.PoolCode, pos.PositionID, s.Weight,
           SUM(s.Weight) OVER (PARTITION BY s.PoolCode ORDER BY pos.PositionID) AS Cum
    FROM #PoolSrc s JOIN dbo.Positions pos ON pos.PositionName = s.PositionName
)
INSERT INTO #Pool
SELECT PoolCode, PositionID, Cum - Weight, Cum, SUM(Weight) OVER (PARTITION BY PoolCode) FROM p;

-- Імена
CREATE TABLE #MaleNames (Id INT IDENTITY PRIMARY KEY, Name NVARCHAR(30));
INSERT INTO #MaleNames (Name) VALUES
 (N'Олександр'),(N'Андрій'),(N'Дмитро'),(N'Максим'),(N'Іван'),(N'Сергій'),(N'Михайло'),(N'Олег'),(N'Юрій'),(N'Богдан'),
 (N'Тарас'),(N'Василь'),(N'Володимир'),(N'Віктор'),(N'Роман'),(N'Артем'),(N'Денис'),(N'Євген'),(N'Ігор'),(N'Назар'),
 (N'Остап'),(N'Павло'),(N'Петро'),(N'Степан'),(N'Ярослав'),(N'Микола'),(N'Віталій'),(N'Владислав'),(N'Кирило'),(N'Антон');

CREATE TABLE #FemaleNames (Id INT IDENTITY PRIMARY KEY, Name NVARCHAR(30));
INSERT INTO #FemaleNames (Name) VALUES
 (N'Олена'),(N'Наталія'),(N'Ірина'),(N'Оксана'),(N'Тетяна'),(N'Юлія'),(N'Марія'),(N'Анна'),(N'Світлана'),(N'Катерина'),
 (N'Людмила'),(N'Галина'),(N'Ольга'),(N'Вікторія'),(N'Дарина'),(N'Софія'),(N'Христина'),(N'Мар''яна'),(N'Анастасія'),(N'Валентина'),
 (N'Лариса'),(N'Надія'),(N'Віра'),(N'Любов'),(N'Інна'),(N'Алла'),(N'Тамара'),(N'Зоряна'),(N'Соломія'),(N'Яна');

-- По батькові: чоловіча і жіноча форми
CREATE TABLE #Patronymics (Id INT IDENTITY PRIMARY KEY, M NVARCHAR(30), F NVARCHAR(30));
INSERT INTO #Patronymics (M, F) VALUES
 (N'Олександрович',N'Олександрівна'),(N'Іванович',N'Іванівна'),(N'Андрійович',N'Андріївна'),(N'Сергійович',N'Сергіївна'),
 (N'Миколайович',N'Миколаївна'),(N'Володимирович',N'Володимирівна'),(N'Петрович',N'Петрівна'),(N'Васильович',N'Василівна'),
 (N'Юрійович',N'Юріївна'),(N'Вікторович',N'Вікторівна'),(N'Олегович',N'Олегівна'),(N'Михайлович',N'Михайлівна'),
 (N'Дмитрович',N'Дмитрівна'),(N'Анатолійович',N'Анатоліївна'),(N'Богданович',N'Богданівна'),(N'Григорович',N'Григорівна'),
 (N'Ігорович',N'Ігорівна'),(N'Леонідович',N'Леонідівна'),(N'Степанович',N'Степанівна'),(N'Валерійович',N'Валеріївна');

-- Прізвища: чоловіча і жіноча форми (у більшості однакові)
CREATE TABLE #Surnames (Id INT IDENTITY PRIMARY KEY, M NVARCHAR(40), F NVARCHAR(40));
INSERT INTO #Surnames (M, F) VALUES
 (N'Шевченко',N'Шевченко'),(N'Коваленко',N'Коваленко'),(N'Бондаренко',N'Бондаренко'),(N'Ткаченко',N'Ткаченко'),
 (N'Кравченко',N'Кравченко'),(N'Олійник',N'Олійник'),(N'Шевчук',N'Шевчук'),(N'Коваль',N'Коваль'),(N'Поліщук',N'Поліщук'),
 (N'Бойко',N'Бойко'),(N'Мельник',N'Мельник'),(N'Ткачук',N'Ткачук'),(N'Савченко',N'Савченко'),(N'Петренко',N'Петренко'),
 (N'Руденко',N'Руденко'),(N'Марченко',N'Марченко'),(N'Мороз',N'Мороз'),(N'Лисенко',N'Лисенко'),(N'Клименко',N'Клименко'),
 (N'Павленко',N'Павленко'),(N'Кравчук',N'Кравчук'),(N'Кузьменко',N'Кузьменко'),(N'Пономаренко',N'Пономаренко'),
 (N'Савчук',N'Савчук'),(N'Василенко',N'Василенко'),(N'Левченко',N'Левченко'),(N'Харченко',N'Харченко'),
 (N'Карпенко',N'Карпенко'),(N'Гончаренко',N'Гончаренко'),(N'Литвиненко',N'Литвиненко'),(N'Мельниченко',N'Мельниченко'),
 (N'Тимошенко',N'Тимошенко'),(N'Ковальчук',N'Ковальчук'),(N'Романенко',N'Романенко'),(N'Гаврилюк',N'Гаврилюк'),
 (N'Бондар',N'Бондар'),(N'Іваненко',N'Іваненко'),(N'Сидоренко',N'Сидоренко'),(N'Яковенко',N'Яковенко'),
 (N'Захарченко',N'Захарченко'),(N'Остапчук',N'Остапчук'),(N'Дячук',N'Дячук'),(N'Гнатюк',N'Гнатюк'),
 (N'Ковальський',N'Ковальська'),(N'Лозинський',N'Лозинська'),(N'Вишневський',N'Вишневська'),(N'Яворський',N'Яворська'),
 (N'Білецький',N'Білецька'),(N'Заїченко',N'Заїченко'),(N'Федоренко',N'Федоренко'),(N'Демченко',N'Демченко'),
 (N'Стасюк',N'Стасюк'),(N'Приходько',N'Приходько'),(N'Головко',N'Головко'),(N'Нестеренко',N'Нестеренко'),
 (N'Гуменюк',N'Гуменюк'),(N'Костенко',N'Костенко'),(N'Онищенко',N'Онищенко'),(N'Панченко',N'Панченко'),(N'Чорновол',N'Чорновол');

CREATE TABLE #Cities (Id INT PRIMARY KEY, Name NVARCHAR(40), WFrom INT, WTo INT);
INSERT INTO #Cities VALUES
 (1, N'Київ', 0, 40), (2, N'Львів', 40, 55), (3, N'Харків', 55, 67), (4, N'Дніпро', 67, 79),
 (5, N'Одеса', 79, 88), (6, N'Вінниця', 88, 94), (7, N'Полтава', 94, 100);
GO

/* ---------- 3. Працівники: випадкові параметри ---------- */
DECLARE @Start DATE = '2006-01-01',
        @End   DATE = '2025-12-31',
        @N     INT  = 100000;   -- кількість працівників за 20 років
DECLARE @TotalDays INT = DATEDIFF(DAY, @Start, @End);
DECLARE @DeptTotal INT = (SELECT MAX(WTo) FROM #DeptW);

-- Випадкове число: CHECKSUM(NEWID()) & 0x7FFFFFFF — невід'ємне ціле, нове для кожного рядка
;WITH Tally AS (
    SELECT TOP (@N) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n
    FROM sys.all_objects a CROSS JOIN sys.all_objects b
)
SELECT n,
       CASE WHEN (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 < 52 THEN 'F' ELSE 'M' END AS Gender,
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rFirst,
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rLast,
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rPatr,
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rHire,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rInitial,     -- 10 % — «перший склад» компанії
       18 * 365 + (CHECKSUM(NEWID()) & 0x7FFFFFFF) % (40 * 365) AS AgeAtHireDays,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rTenureBucket,
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rTenure,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rReason,
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rPhone,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rPhoneFmt,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rEmail,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rCity,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rCityDirty,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % @DeptTotal AS rDept,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 1000 / 1000.0 AS Skill, -- «рівень» у вилці окладу
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rChanges
INTO #E
FROM Tally;

-- Дати прийому, народження, звільнення
SELECT e.*,
       DATEADD(DAY, CASE WHEN e.rInitial < 10 THEN e.rHire % 60 ELSE e.rHire % (@TotalDays - 30) END, @Start) AS HireDate,
       CASE WHEN e.rTenureBucket < 30 THEN  90 + e.rTenure % 640    -- 30 % — до 2 років
            WHEN e.rTenureBucket < 60 THEN 730 + e.rTenure % 1460   -- 30 % — 2–6 років
            WHEN e.rTenureBucket < 85 THEN 2190 + e.rTenure % 2800  -- 25 % — 6–14 років
            ELSE 100000 END AS TenureDays                           -- 15 % — не звільняються
INTO #E1
FROM #E e;

SELECT e.*,
       DATEADD(DAY, -e.AgeAtHireDays, e.HireDate) AS BirthDate,
       DATEADD(YEAR, 65, DATEADD(DAY, -e.AgeAtHireDays, e.HireDate)) AS RetireDate,
       CASE WHEN DATEADD(DAY, e.TenureDays, e.HireDate) <= @End
            THEN DATEADD(DAY, e.TenureDays, e.HireDate) END AS QuitDate
INTO #E2
FROM #E1 e;

SELECT ROW_NUMBER() OVER (ORDER BY e.HireDate, e.n) AS EmployeeID,
       e.*,
       CASE WHEN e.RetireDate <= @End AND (e.QuitDate IS NULL OR e.RetireDate < e.QuitDate)
            THEN e.RetireDate ELSE e.QuitDate END AS TerminationDate
INTO #Emp
FROM #E2 e;

ALTER TABLE #Emp ADD TerminationReasonID TINYINT NULL, EffEnd DATE NULL, HomeDept INT NULL;

UPDATE #Emp
   SET EffEnd = ISNULL(TerminationDate, @End),
       TerminationReasonID = CASE
            WHEN TerminationDate IS NULL       THEN NULL
            WHEN TerminationDate = RetireDate  THEN 5
            WHEN rReason < 55 THEN 1
            WHEN rReason < 70 THEN 2
            WHEN rReason < 78 THEN 3
            WHEN rReason < 88 THEN 4
            WHEN rReason < 93 THEN 6
            ELSE 7 END;

UPDATE e SET HomeDept = w.DepartmentID
FROM #Emp e JOIN #DeptW w ON e.rDept >= w.WFrom AND e.rDept < w.WTo;

CREATE UNIQUE CLUSTERED INDEX IX_Emp ON #Emp (EmployeeID);

/* ---------- 4. Історія посад: дати змін ---------- */
-- Кількість змін залежить від стажу: приблизно одна на 2,5 року, не більше 4
CREATE TABLE #Chg (EmployeeID INT, ChangeDate DATE);

INSERT INTO #Chg (EmployeeID, ChangeDate)
SELECT EmployeeID, HireDate FROM #Emp;

INSERT INTO #Chg (EmployeeID, ChangeDate)
SELECT DISTINCT x.EmployeeID, x.ChangeDate
FROM (
    SELECT e.EmployeeID,
           DATEADD(DAY, 90 + (CHECKSUM(NEWID()) & 0x7FFFFFFF) % (DATEDIFF(DAY, e.HireDate, e.EffEnd) - 90), e.HireDate) AS ChangeDate
    FROM #Emp e
    CROSS JOIN (VALUES (1), (2), (3), (4)) t(k)
    WHERE DATEDIFF(DAY, e.HireDate, e.EffEnd) > 365
      AND t.k <= e.rChanges % (1 + CASE WHEN DATEDIFF(DAY, e.HireDate, e.EffEnd) / 900 > 4 THEN 4
                                         ELSE DATEDIFF(DAY, e.HireDate, e.EffEnd) / 900 END)
) x;

-- Сегменти: кожен рядок — період роботи на одній посаді
SELECT c.EmployeeID,
       ROW_NUMBER() OVER (PARTITION BY c.EmployeeID ORDER BY c.ChangeDate) AS Seq,
       c.ChangeDate AS StartDate,
       ISNULL(DATEADD(DAY, -1, LEAD(c.ChangeDate) OVER (PARTITION BY c.EmployeeID ORDER BY c.ChangeDate)),
              e.TerminationDate) AS EndDate,
       e.HomeDept, e.Skill,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rStay,
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rDept,
       CHECKSUM(NEWID()) & 0x7FFFFFFF AS rPos
INTO #Seg0
FROM (SELECT DISTINCT EmployeeID, ChangeDate FROM #Chg) c
JOIN #Emp e ON e.EmployeeID = c.EmployeeID;

-- Відділ і посада кожного сегмента.
-- Сегмент 1 (прийом): «домашній» відділ, посада — випадкова з пулу дирекції з урахуванням ваг.
-- Наступні сегменти будуються від попереднього (цикл по номеру сегмента):
--   • 75 % залишаються у своєму відділі: 60 % з них — та сама посада (індексація окладу),
--     40 % — підвищення на наступний щабель (керівна посада — лише для 15 % підвищень);
--   • 25 % переводяться в інший відділ (85 % — у межах своєї дирекції)
--     на ту саму посаду, якщо вона там є, або на посаду близького рівня.
SELECT s.*,
       CASE WHEN s.Seq > 1 AND s.rStay >= 75 THEN 1 ELSE 0 END AS IsTransfer,
       CAST(NULL AS INT) AS DepartmentID,
       CAST(NULL AS INT) AS PositionID
INTO #Seg1
FROM #Seg0 s;

CREATE UNIQUE CLUSTERED INDEX IX_Seg1 ON #Seg1 (EmployeeID, Seq);

UPDATE s
   SET DepartmentID = s.HomeDept, PositionID = p.PositionID
FROM #Seg1 s
JOIN #DeptW dw ON dw.DepartmentID = s.HomeDept
JOIN #Pool  p  ON p.PoolCode = dw.PoolCode
              AND s.rPos % p.PoolTotal >= p.WFrom AND s.rPos % p.PoolTotal < p.WTo
WHERE s.Seq = 1;

DECLARE @k INT = 2, @MaxSeq INT = (SELECT MAX(Seq) FROM #Seg1);
WHILE @k <= @MaxSeq
BEGIN
    -- відділ: свій або (при переведенні) інший, переважно в тій самій дирекції
    UPDATE s SET DepartmentID = CASE WHEN s.IsTransfer = 0 THEN prev.DepartmentID ELSE nd.DepartmentID END
    FROM #Seg1 s
    JOIN #Seg1 prev  ON prev.EmployeeID = s.EmployeeID AND prev.Seq = s.Seq - 1
    JOIN #DeptW pdw  ON pdw.DepartmentID = prev.DepartmentID
    OUTER APPLY (
        SELECT TOP (1) w.DepartmentID
        FROM #DeptW w
        WHERE w.DepartmentID <> prev.DepartmentID
          AND (s.rDept % 100 >= 85 OR w.PoolCode = pdw.PoolCode)
        ORDER BY -LOG(((CHECKSUM(NEWID(), w.DepartmentID, s.EmployeeID) & 0x7FFFFFFF) + 1) / 2147483649.0) / (w.WTo - w.WFrom)
    ) nd
    WHERE s.Seq = @k;

    UPDATE s SET PositionID = x.PositionID
    FROM #Seg1 s
    JOIN #Seg1 prev          ON prev.EmployeeID = s.EmployeeID AND prev.Seq = s.Seq - 1
    JOIN dbo.Positions prevp ON prevp.PositionID = prev.PositionID
    JOIN #DeptW dw           ON dw.DepartmentID = s.DepartmentID
    CROSS APPLY (
        SELECT TOP (1) p.PositionID
        FROM #Pool p
        JOIN dbo.Positions pos ON pos.PositionID = p.PositionID
        WHERE p.PoolCode = dw.PoolCode
        ORDER BY
            CASE
                WHEN s.IsTransfer = 0 AND s.rPos % 100 < 60                 -- та сама посада
                    THEN CASE WHEN p.PositionID = prev.PositionID THEN 0 ELSE 9 END
                WHEN s.IsTransfer = 0                                        -- підвищення
                    THEN CASE WHEN pos.MaxSalary > prevp.MaxSalary
                               AND (pos.Category <> N'Керівник' OR prevp.Category = N'Керівник' OR s.rPos % 100 >= 85)
                              THEN 0
                              WHEN p.PositionID = prev.PositionID THEN 1 ELSE 9 END
                ELSE CASE WHEN p.PositionID = prev.PositionID THEN 0         -- переведення
                          WHEN pos.Category = prevp.Category
                               AND pos.MaxSalary BETWEEN prevp.MaxSalary * 0.7 AND prevp.MaxSalary * 1.4 THEN 1
                          WHEN pos.Category = prevp.Category THEN 2
                          ELSE 3 END
            END,
            -- підвищення — на найближчий вищий щабель
            CASE WHEN s.IsTransfer = 0 THEN pos.MaxSalary ELSE 0 END,
            -- серед рівноцінних — зважений випадковий вибір (рідкісні посади обираються рідше)
            -LOG(((CHECKSUM(NEWID(), p.PositionID, s.EmployeeID) & 0x7FFFFFFF) + 1) / 2147483649.0) / (p.WTo - p.WFrom)
    ) x
    WHERE s.Seq = @k;

    SET @k += 1;
END

-- Оклад = вилка посади × «рівень» працівника × індекс року (≈ +12 % на рік, ціни 2025 = 1)
SELECT s.EmployeeID, s.Seq, s.StartDate, s.EndDate, s.DepartmentID, s.PositionID,
       CAST(ROUND((pos.MinSalary + s.Skill * (pos.MaxSalary - pos.MinSalary))
                  * POWER(CAST(1.12 AS FLOAT), YEAR(s.StartDate) - 2025), -1) AS DECIMAL(12,2)) AS Salary
INTO #Seg
FROM #Seg1 s
JOIN dbo.Positions pos ON pos.PositionID = s.PositionID;

-- Індексація окладу з 01.01.2025 для всіх, хто працює і давно не мав змін
-- (щоб поточні оклади були в цінах 2025 року і проходили перевірку «вилки»)
UPDATE s SET EndDate = '2024-12-31'
FROM #Seg s
JOIN #Emp e ON e.EmployeeID = s.EmployeeID
WHERE e.TerminationDate IS NULL
  AND s.EndDate IS NULL
  AND s.StartDate < '2025-01-01';

INSERT INTO #Seg (EmployeeID, Seq, StartDate, EndDate, DepartmentID, PositionID, Salary)
SELECT s.EmployeeID, s.Seq + 1, '2025-01-01', NULL, s.DepartmentID, s.PositionID,
       CAST(ROUND(pos.MinSalary + e.Skill * (pos.MaxSalary - pos.MinSalary), -1) AS DECIMAL(12,2))
FROM #Seg s
JOIN #Emp e ON e.EmployeeID = s.EmployeeID
JOIN dbo.Positions pos ON pos.PositionID = s.PositionID
WHERE e.TerminationDate IS NULL AND s.EndDate = '2024-12-31'
  AND NOT EXISTS (SELECT 1 FROM #Seg s2 WHERE s2.EmployeeID = s.EmployeeID AND s2.Seq > s.Seq);

CREATE CLUSTERED INDEX IX_Seg ON #Seg (EmployeeID, Seq);

/* ---------- 5. Запис працівників ---------- */
SET IDENTITY_INSERT dbo.Employees ON;

INSERT INTO dbo.Employees WITH (TABLOCK)
       (EmployeeID, PersonnelNumber, LastName, FirstName, MiddleName, Gender, BirthDate, Phone, Email, City,
        HireDate, TerminationDate, TerminationReasonID, DepartmentID, PositionID, Salary)
SELECT e.EmployeeID,
       'TN' + RIGHT('00000000' + CAST(e.EmployeeID AS VARCHAR(8)), 8),
       CASE e.Gender WHEN 'M' THEN sn.M ELSE sn.F END,
       CASE e.Gender WHEN 'M' THEN mn.Name ELSE fn.Name END,
       CASE e.Gender WHEN 'M' THEN pt.M ELSE pt.F END,
       e.Gender,
       e.BirthDate,
       -- телефон: 90 % у форматі +380XXXXXXXXX, решта — «брудні» формати або порожньо
       CASE WHEN e.rPhoneFmt < 90 THEN '+380' + op.Code + num.Digits
            WHEN e.rPhoneFmt < 95 THEN '0' + op.Code + num.Digits
            WHEN e.rPhoneFmt < 98 THEN '(0' + op.Code + ') ' + LEFT(num.Digits, 3) + '-' + SUBSTRING(num.Digits, 4, 2) + '-' + RIGHT(num.Digits, 2)
            ELSE NULL END,
       CASE WHEN e.rEmail < 92 THEN 'employee' + CAST(e.EmployeeID AS VARCHAR(10)) + '@hrcorp.com.ua'
            WHEN e.rEmail < 96 THEN 'EMPLOYEE' + CAST(e.EmployeeID AS VARCHAR(10)) + '@HRCORP.COM.UA'
            ELSE NULL END,
       CASE WHEN e.rCityDirty < 96 THEN c.Name
            WHEN e.rCityDirty < 98 THEN N'  ' + LOWER(c.Name) + N' '
            ELSE N'м. ' + c.Name END,
       e.HireDate, e.TerminationDate, e.TerminationReasonID,
       last.DepartmentID, last.PositionID, last.Salary
FROM #Emp e
JOIN #Surnames    sn ON sn.Id = e.rLast  % (SELECT COUNT(*) FROM #Surnames) + 1
JOIN #MaleNames   mn ON mn.Id = e.rFirst % (SELECT COUNT(*) FROM #MaleNames) + 1
JOIN #FemaleNames fn ON fn.Id = e.rFirst % (SELECT COUNT(*) FROM #FemaleNames) + 1
JOIN #Patronymics pt ON pt.Id = e.rPatr  % (SELECT COUNT(*) FROM #Patronymics) + 1
JOIN #Cities      c  ON e.rCity >= c.WFrom AND e.rCity < c.WTo
CROSS APPLY (SELECT CHOOSE(e.rPhone % 12 + 1, '50','66','67','68','73','93','95','96','97','98','99','63') AS Code) op
CROSS APPLY (SELECT RIGHT('0000000' + CAST(e.rPhone % 10000000 AS VARCHAR(7)), 7) AS Digits) num
CROSS APPLY (SELECT TOP (1) s.DepartmentID, s.PositionID, s.Salary
             FROM #Seg s WHERE s.EmployeeID = e.EmployeeID ORDER BY s.Seq DESC) last;

SET IDENTITY_INSERT dbo.Employees OFF;

/* ---------- 6. Історія посад ---------- */
INSERT INTO dbo.PositionHistory WITH (TABLOCK)
       (EmployeeID, DepartmentID, PositionID, Salary, StartDate, EndDate, ChangeReason)
SELECT s.EmployeeID, s.DepartmentID, s.PositionID, s.Salary, s.StartDate, s.EndDate,
       CASE WHEN prev.EmployeeID IS NULL THEN N'Прийом'
            WHEN s.PositionID <> prev.PositionID AND pn.MaxSalary > po.MaxSalary THEN N'Підвищення'
            WHEN s.PositionID <> prev.PositionID OR s.DepartmentID <> prev.DepartmentID THEN N'Переведення'
            ELSE N'Індексація окладу' END
FROM #Seg s
LEFT JOIN #Seg prev ON prev.EmployeeID = s.EmployeeID AND prev.Seq = s.Seq - 1
JOIN dbo.Positions pn ON pn.PositionID = s.PositionID
LEFT JOIN dbo.Positions po ON po.PositionID = prev.PositionID
ORDER BY s.EmployeeID, s.Seq;

/* ---------- 7. Керівники відділів ---------- */
UPDATE d
   SET ManagerEmployeeID = m.EmployeeID
FROM dbo.Departments d
CROSS APPLY (
    SELECT TOP (1) e.EmployeeID
    FROM dbo.Employees e
    JOIN dbo.Positions p ON p.PositionID = e.PositionID
    WHERE e.DepartmentID = d.DepartmentID AND e.TerminationDate IS NULL
    ORDER BY CASE p.Category WHEN N'Керівник' THEN 0 ELSE 1 END, e.Salary DESC, e.HireDate
) m;

/* ---------- 8. Відпустки ---------- */
-- Для кожного працівника і кожного року роботи формуємо:
--   • щорічну відпустку 24 дні: 60 % — двома частинами (лютий–травень + липень–вересень), 40 % — одна;
--   • лікарняний (35 % років) у листопаді;
--   • додаткову / навчальну / без збереження з/п (15 % років) у грудні.
-- Вікна в різних місяцях — тому відпустки одного працівника не перетинаються.
;WITH Years AS (
    SELECT TOP (20) 2005 + ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS Y FROM sys.all_objects
)
SELECT e.EmployeeID, e.HireDate, e.EffEnd, y.Y,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rSplit,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 5   AS rADays,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 115 AS rAStart,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 77  AS rBStart,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rSick,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 30  AS rSickStart,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 12  AS rSickDays,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS rExtra,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 3   AS rExtraType,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 3   AS rExtraStart,
       (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 5   AS rExtraDays
INTO #EY
FROM #Emp e
JOIN Years y ON y.Y BETWEEN YEAR(e.HireDate) AND YEAR(e.EffEnd);

;WITH Cand AS (
    SELECT ey.EmployeeID, ey.HireDate, ey.EffEnd, v.VacationTypeID, v.StartDate, v.Days
    FROM #EY ey
    CROSS APPLY (VALUES
        -- частина 1 щорічної (лише при поділі)
        (CAST(1 AS TINYINT), DATEADD(DAY, ey.rAStart, DATEFROMPARTS(ey.Y, 2, 1)), 10 + ey.rADays,
         CASE WHEN ey.rSplit < 60 THEN 1 ELSE 0 END),
        -- частина 2 (або вся щорічна)
        (CAST(1 AS TINYINT), DATEADD(DAY, ey.rBStart, DATEFROMPARTS(ey.Y, 7, 1)),
         CASE WHEN ey.rSplit < 60 THEN 24 - (10 + ey.rADays) ELSE 24 END, 1),
        -- лікарняний
        (CAST(5 AS TINYINT), DATEADD(DAY, ey.rSickStart, DATEFROMPARTS(ey.Y, 11, 1)), 3 + ey.rSickDays,
         CASE WHEN ey.rSick < 35 THEN 1 ELSE 0 END),
        -- додаткова / навчальна / без збереження з/п
        (CAST(2 + ey.rExtraType AS TINYINT), DATEADD(DAY, ey.rExtraStart, DATEFROMPARTS(ey.Y, 12, 15)), 3 + ey.rExtraDays,
         CASE WHEN ey.rExtra < 15 THEN 1 ELSE 0 END)
    ) v(VacationTypeID, StartDate, Days, Include)
    WHERE v.Include = 1
)
INSERT INTO dbo.Vacations WITH (TABLOCK) (EmployeeID, VacationTypeID, StartDate, EndDate, Status, RequestDate)
SELECT c.EmployeeID, c.VacationTypeID, c.StartDate, DATEADD(DAY, c.Days - 1, c.StartDate),
       N'Використано',
       DATEADD(DAY, -(7 + (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 24), c.StartDate)
FROM Cand c
WHERE c.StartDate >= c.HireDate
  AND DATEADD(DAY, c.Days - 1, c.StartDate) <= c.EffEnd
  -- перша щорічна відпустка — не раніше ніж через 6 місяців роботи
  AND (c.VacationTypeID <> 1 OR c.StartDate >= DATEADD(MONTH, 6, c.HireDate))
ORDER BY c.EmployeeID, c.StartDate;

-- ~3 % заяв на відпустку скасовано
UPDATE dbo.Vacations
   SET Status = N'Скасовано'
 WHERE (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 < 3;

/* ---------- 9. Щомісячні нарахування окладу ---------- */
;WITH Months AS (
    SELECT TOP (240) DATEADD(MONTH, ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, CAST('2006-01-01' AS DATE)) AS MonthStart
    FROM sys.all_objects
),
Overlap AS (    -- перетин кожного запису історії з кожним місяцем
    SELECT h.EmployeeID, m.MonthStart, h.DepartmentID, h.PositionID, h.StartDate,
           DATEDIFF(DAY,
                    CASE WHEN h.StartDate > m.MonthStart THEN h.StartDate ELSE m.MonthStart END,
                    CASE WHEN ISNULL(h.EndDate, '2025-12-31') < EOMONTH(m.MonthStart)
                         THEN ISNULL(h.EndDate, '2025-12-31') ELSE EOMONTH(m.MonthStart) END) + 1 AS Days,
           h.Salary, DAY(EOMONTH(m.MonthStart)) AS DaysInMonth
    FROM dbo.PositionHistory h
    JOIN Months m
      ON m.MonthStart <= ISNULL(h.EndDate, '2025-12-31')
     AND EOMONTH(m.MonthStart) >= h.StartDate
),
PerMonth AS (   -- якщо в місяці була зміна посади — сумуємо, відділ/посаду беремо з останнього запису
    SELECT EmployeeID, MonthStart,
           SUM(Days) OVER (PARTITION BY EmployeeID, MonthStart) AS WorkedDays,
           SUM(Salary * Days / DaysInMonth) OVER (PARTITION BY EmployeeID, MonthStart) AS BaseAmount,
           DepartmentID, PositionID,
           ROW_NUMBER() OVER (PARTITION BY EmployeeID, MonthStart ORDER BY StartDate DESC) AS rn
    FROM Overlap
)
INSERT INTO dbo.PayrollAccruals WITH (TABLOCK)
       (EmployeeID, PeriodStart, DepartmentID, PositionID, WorkedDays, BaseAmount, BonusAmount)
SELECT p.EmployeeID, p.MonthStart, p.DepartmentID, p.PositionID, p.WorkedDays,
       CAST(ROUND(p.BaseAmount, 2) AS DECIMAL(12,2)),
       CAST(ROUND(p.BaseAmount *
            CASE WHEN MONTH(p.MonthStart) = 12 AND r.r1 < 60 THEN 0.10 + r.r2 / 100.0           -- річна премія 10–30 %
                 WHEN MONTH(p.MonthStart) IN (3, 6, 9) AND r.r1 < 25 THEN 0.05 + r.r2 / 200.0 -- квартальна 5–15 %
                 ELSE 0 END, 2) AS DECIMAL(12,2))
FROM PerMonth p
CROSS APPLY (SELECT (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 100 AS r1,
                    (CHECKSUM(NEWID()) & 0x7FFFFFFF) % 21  AS r2) r
WHERE p.rn = 1
ORDER BY p.EmployeeID, p.MonthStart;
GO

/* ---------- 10. Увімкнення тригерів, оновлення статистики ---------- */
ENABLE TRIGGER ALL ON dbo.Employees;
ENABLE TRIGGER ALL ON dbo.Vacations;
ENABLE TRIGGER ALL ON dbo.Departments;

UPDATE STATISTICS dbo.Employees       WITH FULLSCAN;
UPDATE STATISTICS dbo.PositionHistory WITH FULLSCAN;
UPDATE STATISTICS dbo.Vacations       WITH FULLSCAN;
UPDATE STATISTICS dbo.PayrollAccruals;
GO

/* ---------- 11. Підсумок ---------- */
SELECT 'Departments'      AS TableName, COUNT_BIG(*) AS Rows FROM dbo.Departments
UNION ALL SELECT 'Positions',          COUNT_BIG(*) FROM dbo.Positions
UNION ALL SELECT 'VacationTypes',      COUNT_BIG(*) FROM dbo.VacationTypes
UNION ALL SELECT 'TerminationReasons', COUNT_BIG(*) FROM dbo.TerminationReasons
UNION ALL SELECT 'Employees',          COUNT_BIG(*) FROM dbo.Employees
UNION ALL SELECT 'PositionHistory',    COUNT_BIG(*) FROM dbo.PositionHistory
UNION ALL SELECT 'Vacations',          COUNT_BIG(*) FROM dbo.Vacations
UNION ALL SELECT 'PayrollAccruals',    COUNT_BIG(*) FROM dbo.PayrollAccruals;
GO
