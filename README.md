# Курсова робота «Надвеликі бази даних» — Варіант 7 «Облік кадрів»

**Тема:** Розробка та аналіз надвеликої бази даних з використанням технологій Microsoft SQL Server
**Студентка:** _ПІБ_ · **Група:** _назва групи_ · **Викладач:** _ПІБ_

Система обліку кадрів великої компанії: працівники, відділи, посади, історія переміщень, відпустки та щомісячні нарахування окладу за **20 років (2006–2025)**. Над OLTP-базою будуються сховище даних (SSIS), OLAP-куб (SSAS) і аналітичні звіти (SSRS).

## Стан виконання

| Етап | Що зроблено | Стан |
|---|---|---|
| 1. Проєктування БД | Таблиці (3НФ), обмеження, індекси, 4 тригери, 4 функції, 9 процедур | ✅ готово |
| 2. Генерація даних | 7 127 048 записів, перевірка якості | ✅ готово |
| 3. ETL (SSIS) | Сховище HR_DW (зірка: 6 вимірів, 3 факти + агрегат), 6 пакетів SSIS, SCD 1/2, інкремент, аудит | ✅ готово |
| 4. OLAP-куб (SSAS) | База HR_OLAP, куб «Кадри»: 6 вимірів, 19 мір (Sum/Count/Min/Max/Average/Distinct Count), 11 MDX-обчислень (з ковзним середнім), 3 KPI, партиції, агрегації 34,6 %, перспективи, резервна копія HR_OLAP.abf | ✅ готово |
| 5. Звіти (SSRS) | 5 звітів варіанту (параметри, діаграми, групування, drill-down, матриця) + дашборд із 5 діаграмами, 5 KPI-картками і шкалою (gauge) | ✅ готово |

## Предметна область

Компанія з 6 дирекціями та 31 відділом у 4 містах (Київ, Львів, Харків, Дніпро). Кадрова служба веде облік:

- **працівників**: особисті дані, дата прийому, дата й причина звільнення;
- **відділів**: дворівнева ієрархія «дирекція → відділ», у кожного відділу є керівник;
- **посад**: категорія (робітник / спеціаліст / керівник) і «вилка» окладу;
- **історії посад**: кожен прийом, переведення, підвищення та індексація окладу;
- **відпусток**: щорічні, додаткові, навчальні, без збереження з/п, лікарняні, декретні;
- **нарахувань окладу**: щомісяця, пропорційно відпрацьованим дням, з премією.

### Бізнес-процеси
1. Прийом на роботу → створюється картка працівника і перший запис історії «Прийом».
2. Переведення / підвищення / зміна окладу → закривається поточний запис історії, відкривається новий.
3. Оформлення відпустки → перевірка перетинів, періоду роботи і річного ліміту.
4. Щомісячне нарахування окладу (+ квартальні та річні премії).
5. Звільнення → закриття історії, скасування майбутніх відпусток, зняття з посади керівника.

### Бізнес-правила (реалізовані тригерами та обмеженнями)
| № | Правило | Реалізація |
|---|---|---|
| БП-1 | Відпустки одного працівника не перетинаються | `trg_Vacations_Validate` |
| БП-2 | Відпустка — лише в період роботи | `trg_Vacations_Validate` |
| БП-3 | Річний ліміт днів для типу відпустки (24 дні щорічної тощо) | `trg_Vacations_Validate` |
| БП-4 | Оклад працівника — у «вилці» посади | `trg_Employees_SalaryRange` |
| БП-5 | Кожна зміна відділу/посади/окладу автоматично потрапляє в історію | `trg_Employees_History` |
| БП-6 | Звільнений керівник автоматично знімається з посади керівника відділу | `trg_Employees_History` |
| БП-7 | Керівник відділу — працівник цього відділу, не звільнений | `trg_Departments_Manager` |
| — | Вік при прийомі ≥ 16 років; дата звільнення ≥ дати прийому; причина звільнення лише разом із датою | `CHECK` |

## ER-діаграма (логічна модель, нотація Crow's Foot)

```mermaid
erDiagram
    Departments ||--o{ Departments : "підпорядковує"
    Departments ||--o{ Employees : "поточний відділ"
    Employees  |o--o| Departments : "керує"
    Positions  ||--o{ Employees : "поточна посада"
    TerminationReasons ||--o{ Employees : "причина звільнення"
    Employees  ||--|{ PositionHistory : "має історію"
    Departments ||--o{ PositionHistory : ""
    Positions  ||--o{ PositionHistory : ""
    Employees  ||--o{ Vacations : "бере"
    VacationTypes ||--o{ Vacations : "тип"
    Employees  ||--o{ PayrollAccruals : "отримує"
    Departments ||--o{ PayrollAccruals : ""
    Positions  ||--o{ PayrollAccruals : ""

    Departments {
        int DepartmentID PK
        varchar DepartmentCode UK
        nvarchar DepartmentName UK
        int ParentDepartmentID FK
        int ManagerEmployeeID FK
        nvarchar City
        date CreatedDate
        bit IsActive
    }
    Positions {
        int PositionID PK
        nvarchar PositionName UK
        nvarchar Category
        decimal MinSalary
        decimal MaxSalary
    }
    Employees {
        int EmployeeID PK
        varchar PersonnelNumber UK
        nvarchar LastName
        nvarchar FirstName
        nvarchar MiddleName
        char Gender
        date BirthDate
        varchar Phone
        varchar Email
        nvarchar City
        date HireDate
        date TerminationDate
        tinyint TerminationReasonID FK
        int DepartmentID FK
        int PositionID FK
        decimal Salary
    }
    PositionHistory {
        int HistoryID PK
        int EmployeeID FK
        int DepartmentID FK
        int PositionID FK
        decimal Salary
        date StartDate
        date EndDate
        nvarchar ChangeReason
    }
    Vacations {
        int VacationID PK
        int EmployeeID FK
        tinyint VacationTypeID FK
        date StartDate
        date EndDate
        int DaysCount "обчислюване"
        nvarchar Status
        date RequestDate
    }
    VacationTypes {
        tinyint VacationTypeID PK
        nvarchar TypeName UK
        bit IsPaid
        smallint MaxDaysPerYear
    }
    TerminationReasons {
        tinyint TerminationReasonID PK
        nvarchar ReasonName
        bit IsVoluntary
    }
    PayrollAccruals {
        bigint AccrualID PK
        int EmployeeID FK
        date PeriodStart
        int DepartmentID FK
        int PositionID FK
        tinyint WorkedDays
        decimal BaseAmount
        decimal BonusAmount
        decimal GrossAmount "обчислюване"
    }
```

### Кардинальність зв'язків
- Відділ **1 : N** працівники (у працівника рівно один поточний відділ).
- Відділ **1 : N** відділи (ієрархія; дирекція не має батьківського відділу).
- Працівник **0..1 : 0..1** відділ як керівник.
- Працівник **1 : N** історія посад (щонайменше один запис «Прийом»).
- Працівник **1 : N** відпустки; тип відпустки **1 : N** відпустки.
- Працівник **1 : N** нарахування (не більше одного за місяць — `UNIQUE(EmployeeID, PeriodStart)`).

### Нормалізація та обґрунтована денормалізація
Усі таблиці в **3НФ**: атомарні значення (1НФ), прості первинні ключі (2НФ), немає транзитивних залежностей (довідники посад, відділів, типів відпусток і причин звільнення винесено окремо).

Свідома денормалізація (заради продуктивності на великих обсягах):
1. `Employees.DepartmentID / PositionID / Salary` дублюють останній запис `PositionHistory`. Найчастіший запит «хто зараз де працює» не потребує пошуку по історії. Узгодженість підтримує тригер `trg_Employees_History`.
2. `PayrollAccruals.DepartmentID / PositionID` дублюють відділ і посаду на момент нарахування. Аналітика фонду оплати праці по відділах (≈ 900 тис. рядків) не потребує з'єднання з історією за діапазоном дат.

### Індекси
Окрім кластерних індексів на первинних ключах створено 14 некластерних: під усі зовнішні ключі та під запити обов'язкових звітів. Серед них покривні (`INCLUDE`) і фільтрований `IX_Employees_TerminationDate … WHERE TerminationDate IS NOT NULL` (лише звільнені — для аналізу плинності).

## Обов'язкові звіти варіанту → процедури

| № | Звіт | Процедура |
|---|---|---|
| 1 | Список працівників відділу | `usp_Report_DepartmentEmployees` |
| 2 | Використання відпусток з підсумками | `usp_Report_VacationUsage` (ROLLUP) |
| 3 | Довідка працівника про посаду та оклад | `usp_Report_EmployeeCertificate` |
| 4 | Список відділів з керівниками | `usp_Report_DepartmentsWithManagers` |
| 5 | Аналіз плинності кадрів | `usp_Report_Turnover` |

Операційні процедури: `usp_HireEmployee`, `usp_TransferEmployee`, `usp_TerminateEmployee`, `usp_RegisterVacation`.
Функції: `fn_TenureYears`, `fn_VacationDaysUsed`, `fn_HeadcountOnDate`, `fn_EmployeePositionOnDate`.

## Згенеровані дані

Генерація — власний T-SQL-скрипт (без зовнішніх інструментів), ≈ 13 хвилин на SQL Server 2022 Developer. Кількість рядків трохи відрізняється при кожному запуску (дані випадкові):

| Таблиця | Записів | Вимога |
|---|---|---|
| PayrollAccruals (факти) | 5 898 958 | ≥ 500 000 у таблиці фактів ✅ |
| Vacations (факти) | 937 363 | ≥ 100 000 відпусток ✅ |
| PositionHistory | 190 727 | історія за 20 років ✅ |
| Employees (довідник) | 100 000 | ≥ 10 000 працівників, ≥ 100 000 у довідниках ✅ |
| **Усього** | **7 127 048** | ≥ 500 000 ✅ |

Чисельність одночасно працюючих зростає з 13 тис. (2006) до 30,5 тис. (2025).

Реалістичність: українські ПІБ з правильним по батькові; вік при прийомі 18–58 років, пенсія в 65; плинність ≈ 13–14 % на рік; оклади індексуються ≈ 12 % на рік; щорічна відпустка 24 дні (одна або дві частини), перша — не раніше ніж через 6 місяців роботи; кар'єрні переміщення переважно в межах своєї дирекції.

Для етапу ETL навмисно додано «брудні» дані: телефони в різних форматах, e-mail у верхньому регістрі, міста з зайвими пробілами чи префіксом «м.».

## Етап 3. ETL (SSIS) і сховище даних HR_DW

### Сховище даних (схема «зірка»)

Скрипт: `SSIS_Projects/HR_DW_Database/01_CREATE_HR_DW.sql` (база `HR_DW`, схеми `dbo`, `stg`, `etl`).

| Таблиця | Тип | SCD / завантаження |
|---|---|---|
| DimDate | вимір | генерується SQL + свята з CSV (Flat File) |
| DimDepartment (з дирекцією) | вимір | SCD 1 |
| DimPosition (з діапазоном окладу) | вимір | SCD 1 |
| DimVacationType | вимір | SCD 1 |
| DimTerminationReason | вимір | SCD 1 |
| DimEmployee | вимір | **SCD 2** за містом (ValidFrom / ValidTo / IsCurrent), SCD 1 за телефоном, e-mail, ПІБ |
| FactPayroll | факт | інкремент за водяним знаком AccrualID, цикл по роках |
| FactVacation | факт | інкремент за водяним знаком VacationID |
| FactEmployeeMovement | факт | прийоми, переведення, звільнення (повне перезавантаження) |
| AggPayrollDepartmentMonth | агрегат | ФОП по відділу і місяцю |

У кожному вимірі є «невідомий» член з ключем −1. Аудит: `etl.PackageLog`, `etl.ErrorRows`, `etl.EventLog`, `etl.Watermark`, `etl.EtlReport`, представлення `etl.vw_LastRun`, а також стандартний журнал SSIS `dbo.sysssislog`.

### Пакети (`SSIS_Projects/HR_ETL/HR_ETL.dtproj`)

| Пакет | Що робить |
|---|---|
| 00_Master | Sequence «Виміри» (01 → 02), Sequence «Факти» (03, потім 04 і 05 паралельно), **Script Task** «Звіт ETL і звірка даних» |
| 01_DimDate | календар 2006–2026, свята з `Data/ukraine_holidays.csv` |
| 02_Dimensions | SCD 1 для довідників; DimEmployee: очищення → Lookup поточної версії → Conditional Split (SCD 2 / SCD 1) → Union All → stg → процедура застосування змін; перевірка якості контактів |
| 03_FactPayroll | водяний знак → **Foreach Loop** по роках (видалення неповного року для відновлення, Data Flow, лічильники) → агрегат; checkpoint-файл |
| 04_FactVacation | інкремент, відкидання скасованих, 4 Lookup |
| 05_FactMovement | Union All двох джерел подій, 4 Lookup |

Використані елементи: OLE DB Source / Destination, Flat File Source, Execute SQL Task, Execute Package Task, Script Task, Foreach Loop Container, Sequence Container, Event Handler OnError (у кожному пакеті), SQL Server log provider.
Трансформації (7 типів): Derived Column, Data Conversion, Conditional Split, Lookup, Row Count, Union All, Aggregate; рядки з помилками (Lookup No Match, некоректні суми) записуються в `etl.ErrorRows`.

### Результати запуску

| Показник | Значення |
|---|---|
| Повне завантаження (порожнє HR_DW) | 3,6 хв |
| DimEmployee | 100 000 |
| FactPayroll | 5 898 958 |
| FactVacation | 937 363 (937 364 після демонстраційного інкремента) |
| FactEmployeeMovement | 260 198 |
| AggPayrollDepartmentMonth | 8 880 |
| Повторний (інкрементний) запуск | 20 с, 0 нових рядків |
| Звірка OLTP ↔ DW (Script Task) | усі рядки «OK», розбіжностей немає |

Демонстрація SCD та інкременту: `SSIS_Projects/HR_DW_Database/02_DEMO_INCREMENTAL.sql` (3 працівники переїхали → нові версії рядка SCD 2, 2 телефони → SCD 1, 1 нова відпустка → інкремент).

### Скріншоти Visual Studio

- [08 — Control Flow головного пакета](Documentation/screenshots/08_SSIS_00_Master_ControlFlow.png)
- [09 — Event Handler OnError](Documentation/screenshots/09_SSIS_EventHandler_OnError.png)
- [10 — Foreach Loop у 03_FactPayroll](Documentation/screenshots/10_SSIS_03_FactPayroll_ForeachLoop.png)
- [11 — Data Flow FactPayroll (Lookup, Conditional Split, помилкові рядки)](Documentation/screenshots/11_SSIS_03_FactPayroll_DataFlow.png)
- [12 — Data Flow DimEmployee (SCD 1/2)](Documentation/screenshots/12_SSIS_02_DimEmployee_SCD.png)

### Як запустити етап 3

1. Виконати `SSIS_Projects/HR_DW_Database/01_CREATE_HR_DW.sql` (⚠️ перестворює `HR_DW`).
2. Відкрити `SSIS_Projects/HR_ETL/HR_ETL.dtproj` у Visual Studio 2022 (розширення SQL Server Integration Services Projects), відкрити `00_Master.dtsx` і натиснути **Start**; або з командного рядка:

```powershell
cd SSIS_Projects\HR_ETL\bin\Development; & "C:\Program Files\Microsoft SQL Server\160\DTS\Binn\DTExec.exe" /Project HR_ETL.ispac /Package 00_Master.dtsx
```

3. Переглянути журнал: `SELECT * FROM HR_DW.etl.vw_LastRun;` і звіт: `SELECT TOP 1 * FROM HR_DW.etl.EtlReport ORDER BY ReportID DESC;`

Пакети згенеровано програмно через об'єктну модель SSIS (`SSIS_Projects/Generator`), щоб їх можна було відтворити однією командою `build_and_generate.ps1`.

## Етап 4. OLAP-куб (SSAS)

База Analysis Services **HR_OLAP** (багатовимірний режим), куб **«Кадри»** поверх HR_DW. Проєкт Visual Studio: `SSAS_Projects/HR_OLAP/HR_OLAP.sln`.

### Виміри та ієрархії (6)

| Вимір | Ієрархії й атрибути |
|---|---|
| Дата (тип Time) | **Календар**: Рік → Квартал → Місяць → День; Місяць року, День тижня, Тип дня (робочий / вихідний / святковий) |
| Відділ | **Структура**: Дирекція → Відділ; Місто відділу |
| Посада | **Категорії посад**: Категорія → Посада; Діапазон окладу |
| Працівник (SCD 2) | **Демографія**: Стать → Вікова група; **Географія**: Місто → Працівник; Статус, Версія запису |
| Тип відпустки | **Види відпусток**: Оплачуваність → Тип |
| Причина звільнення | **Причини**: Ініціатива → Причина |

### Групи мір і міри (4 групи, 19 мір)

| Група мір | Міри |
|---|---|
| Нарахування (FactPayroll, 3 партиції) | Фонд оплати праці, Оклад нараховано, Премії, Відпрацьовано днів, Мінімальне нарахування (Min), Максимальне нарахування (Max), Середній оклад за періодами (Average), Кількість нарахувань (Count) |
| Працівники з нарахуваннями | Кількість працівників (Distinct Count) |
| Відпустки (FactVacation) | Днів відпустки, Оплачуваних днів, Днів від оформлення до початку, Кількість відпусток |
| Рух персоналу (FactEmployeeMovement) | Прийнято, Звільнено, Карʼєрні переміщення, Зміна чисельності, Зміна окладів, Кількість кадрових подій |

### MDX-обчислення (скрипт куба)

1. **Середня зарплата** — ФОП / кількість нарахувань.
2. **Частка премій** у ФОП.
3. **ФОП з початку року** — `PeriodsToDate` (YTD).
4. **ФОП минулого року** — `ParallelPeriod`.
5. **Приріст ФОП** до попереднього року, %.
6. **Чисельність на кінець періоду** — накопичена сума зміни чисельності.
7. **Плинність кадрів** — звільнені / чисельність.
8. **Середня тривалість відпустки**.
9. **Частка у ФОП дирекції** — частка від батьківського члена ієрархії (`.Parent`).
10. **Ранг відділу за ФОП** серед відділів дирекції (`Rank`, `Order`).

Також у скрипті є іменовані набори «Топ-5 відділів за ФОП» (`TopCount`) і «Останні 5 років», а також `SCOPE`, який прибирає плинність на рівні дня.

### KPI (3)

| KPI | Значення | Ціль | Індикатор |
|---|---|---|---|
| Плинність кадрів | [Плинність кадрів] | ≤ 12 % | світлофор + тренд до минулого року |
| Зростання ФОП | [Приріст ФОП] | ≥ 10 % | шкала + стрілка |
| Використання відпусток | [Середня тривалість відпустки] | 12 днів | фігури |

### Інше

- **Партиції**: група «Нарахування» поділена на 3 партиції (2006–2012, 2013–2018, 2019–2026), режим MOLAP.
- **Агрегації**: дизайн «Агрегації ФОП» з 4 агрегацій (Рік × Дирекція, Місяць × Відділ, Рік × Категорія, Квартал × Стать × Вікова група).
- **Перспективи**: «Фінанси» (ФОП) і «Персонал» (рух персоналу, відпустки).
- **Дія drill-through**: «Деталі кадрових подій».
- Іменовані обчислення в DSV: підписи дат, тип дня, ознаки прийому, звільнення й переміщення, оплачувані дні.

### Результати

| Перевірка | Куб | HR_DW (SQL) |
|---|---|---|
| Фонд оплати праці | 63 471 706 168,10 | 63 471 706 168,10 |
| Кількість нарахувань | 5 898 958 | 5 898 958 |
| Кількість відпусток | 937 364 | 937 364 |
| Кадрові події | 260 198 | 260 198 |
| Чисельність (зараз) | 30 529 | 30 529 |

Повна обробка (ProcessFull) триває ≈ 25 с, кожен з 10 демонстраційних MDX-запитів виконується до 0,2 с.
Запити для захисту: `SSAS_Projects/MDX_Queries/01_DEMO_MDX.mdx`.

### Скріншоти

- [13 — структура куба (групи мір, виміри, DSV)](Documentation/screenshots/13_SSAS_Cube_Structure.png)
- [14 — MDX-обчислення](Documentation/screenshots/14_SSAS_Calculations.png)
- [15 — KPI «Плинність кадрів»](Documentation/screenshots/15_SSAS_KPI.png)
- [16 — партиції й агрегації](Documentation/screenshots/16_SSAS_Partitions.png)
- [17 — MDX: рух персоналу, плинність і KPI (SSMS)](Documentation/screenshots/17_SSAS_MDX_Turnover_KPI.png)
- [18 — MDX: ФОП, середня зарплата, приріст до минулого року](Documentation/screenshots/18_SSAS_MDX_Payroll_YoY.png)

### Як запустити етап 4

```powershell
.\SSAS_Projects\Generator\build_and_deploy.ps1
```

Скрипт створює базу HR_OLAP на `.\LOCALHOST` (⚠️ перестворює її, якщо вона вже є), обробляє її і записує файли проєкту в `SSAS_Projects/HR_OLAP`.
Службі SSAS (`NT Service\MSOLAP$LOCALHOST`) потрібен доступ на читання до HR_DW (роль `db_datareader`).
У Visual Studio можна відкрити `HR_OLAP.sln`. Щоб вкладка **Browser** запрацювала, спочатку виконайте **Build → Deploy HR_OLAP**.
MDX-запити: SSMS → Connect → Analysis Services → `.\LOCALHOST` → File → Open `01_DEMO_MDX.mdx` → база HR_OLAP → виділити запит → F5.

## Етап 5. Звіти SSRS

Проєкт **Report Server Project** `SSRS_Projects/HR_Reports` (Visual Studio 2022 + розширення *Microsoft Reporting Services Projects*). Спільні джерела даних: `HR_OLTP.rds` (звіти 1–5, 8), `HR_DW.rds` (дашборд) і `HR_OLAP.rds` (OLAP-куб, MDX, звіт 7: ковзне середнє, підзвіт, drill-through на дашборд; у звітах 1, 2, 7 - інтерактивне сортування, Document Map); підключення — Windows-автентифікація до `.\LOCALHOST`.

| № | Звіт | Джерело | Параметри | Елементи |
|---|---|---|---|---|
| 1 | `01_DepartmentEmployees` — список працівників відділу | `usp_Report_DepartmentEmployees` | дирекція → відділ (каскадні списки), «з підлеглими», «лише працюючі» | таблиця, групування за відділом, середній оклад, підсумок |
| 2 | `02_VacationUsage` — використання відпусток | `usp_Report_VacationUsage` (ROLLUP) | період «з–по», відділ (або всі) | стовпчикова діаграма за типами, таблиця з підсумками по відділу й загальним (виділення рядків) |
| 3 | `03_EmployeeCertificate` — довідка працівника | `usp_Report_EmployeeCertificate` | табельний номер (EmployeeID знаходить прихований параметр-запит) | форма-картка, історія переміщень і окладів, підпис |
| 4 | `04_DepartmentsWithManagers` — відділи з керівниками | `usp_Report_DepartmentsWithManagers` | місто (мультивибір) | **drill-down** за дирекціями (згортання/розгортання), штат по групах і загалом |
| 5 | `05_Turnover` — аналіз плинності кадрів | `usp_Report_Turnover` | рік «з» і «по» | комбінована діаграма (прийнято/звільнено + лінія плинності на другій осі), матриця «відділ × рік» з умовним форматуванням |
| 6 | `06_HR_Dashboard` — дашборд кадрової аналітики | сховище HR_DW (агрегат `AggPayrollDepartmentMonth`, факти руху й відпусток) | рік | 5 KPI-карток (ФОП із приростом, середнє нарахування, прийнято/звільнено, чисельність, відпустки), лінійна діаграма ФОП за роками, порівняння місяців із минулим роком, кругова за дирекціями, топ-10 відділів, **gauge** плинності |

### Скріншоти

- [19 — звіт 1: список працівників відділу (каскадні параметри, групи)](Documentation/screenshots/19_SSRS_01_DepartmentEmployees.png)
- [20 — звіт 2: використання відпусток (діаграма + ROLLUP-підсумки)](Documentation/screenshots/20_SSRS_02_VacationUsage.png)
- [21 — звіт 3: довідка працівника](Documentation/screenshots/21_SSRS_03_EmployeeCertificate.png)
- [22 — звіт 4: відділи з керівниками (drill-down)](Documentation/screenshots/22_SSRS_04_DepartmentsWithManagers.png)
- [23 — звіт 5: плинність кадрів (діаграма + матриця)](Documentation/screenshots/23_SSRS_05_Turnover.png)
- [24 — дашборд кадрової аналітики](Documentation/screenshots/24_SSRS_06_Dashboard.png)

### Як відкрити і переглянути

1. Відкрити `SSRS_Projects/HR_Reports.sln` у Visual Studio 2022. Якщо тип проєкту не завантажується — встановити розширення **Microsoft Reporting Services Projects** (Extensions → Manage Extensions).
2. ⚠️ Проєкт краще тримати в **короткому шляху** (наприклад, `C:\nvbd\…`): збірка VS не створює `bin\Debug`, якщо повний шлях до файлу перевищує 260 символів.
3. У Solution Explorer двічі клацнути потрібний `.rdl` → вкладка **Preview** (параметри вгорі, кнопка **View Report**).
4. Підключення змінюється в `HR_OLTP.rds` / `HR_DW.rds` (за замовчуванням `.\LOCALHOST`).
5. Файли звітів можна перестворити: `.\SSRS_Projects\Generator\make_reports.ps1` (необов'язковий параметр `-Server`, `-Out`).

**Розгортання на сервер звітів.** Для цього потрібна налаштована служба SSRS (Report Server Configuration Manager → база `ReportServer`, URL `http://localhost/reportserver`, запуск від імені адміністратора). Після цього: Build → Deploy у Visual Studio (у властивостях проєкту `TargetServerURL` уже `http://localhost/reportserver`). Звіти й джерела даних не змінюються.

## Структура репозиторію

```
Kursova_NVBD_Variant_07/
├── README.md
├── Database/
│   ├── 01_CREATE_DATABASE.sql
│   ├── 02_CREATE_TABLES.sql
│   ├── 03_CREATE_CONSTRAINTS.sql   (обмеження + індекси)
│   ├── 04_CREATE_TRIGGERS.sql
│   ├── 05_CREATE_PROCEDURES.sql    (функції + процедури)
│   ├── 06_TESTS.sql                (тести обмежень, тригерів, звітів)
│   └── 07_DEMO_QUERIES.sql         (запити для демонстрації на захисті)
├── Documentation/
│   ├── Explanatory_Note/           (пояснювальна записка: .docx, parts/*.md, build_note.ps1)
│   └── screenshots/                (скріншоти результатів у SSMS)
├── DataGeneration/
│   ├── 01_GENERATE_DATA.sql
│   └── 02_VERIFY_DATA.sql
├── SSIS_Projects/   (етап 3)
│   ├── HR_DW_Database/   (01_CREATE_HR_DW.sql, 02_DEMO_INCREMENTAL.sql)
│   ├── HR_ETL/           (HR_ETL.dtproj, 00–05 *.dtsx, Data/, bin/Development/HR_ETL.ispac)
│   └── Generator/        (C#-генератор пакетів)
├── SSAS_Projects/   (етап 4)
│   ├── HR_OLAP/          (HR_OLAP.sln, .dwproj, .ds, .dsv, 6 × .dim, Кадри.cube, Кадри.partitions)
│   ├── MDX_Queries/      (01_DEMO_MDX.mdx — 10 запитів)
│   └── Generator/        (C#-генератор куба через AMO, build_and_deploy.ps1)
├── SSRS_Projects/   (етап 5)
│   ├── HR_Reports.sln
│   ├── HR_Reports/       (HR_Reports.rptproj, HR_OLTP.rds, HR_DW.rds, 01–08 *.rdl, HR_OLAP.rds)
│   └── Generator/        (make_reports.ps1 — генератор RDL-звітів)
└── .gitignore
```

## Як запустити

**У SQL Server Management Studio:** відкрити й виконати (F5) файли по черзі:
`Database/01 … 05` → `DataGeneration/01_GENERATE_DATA.sql` → `DataGeneration/02_VERIFY_DATA.sql` → `Database/06_TESTS.sql`.

**З командного рядка** (сервер `.\LOCALHOST` — SQL Server 2022 Developer з SSIS/SSAS/SSRS; замініть на назву свого):

```powershell
$files = "Database\01_CREATE_DATABASE.sql","Database\02_CREATE_TABLES.sql","Database\03_CREATE_CONSTRAINTS.sql","Database\04_CREATE_TRIGGERS.sql","Database\05_CREATE_PROCEDURES.sql","DataGeneration\01_GENERATE_DATA.sql","DataGeneration\02_VERIFY_DATA.sql","Database\06_TESTS.sql"
foreach ($f in $files) { sqlcmd -S ".\LOCALHOST" -E -C -b -f 65001 -i $f }
```

У SSMS при підключенні до локального сервера увімкніть **Options → Trust server certificate**.

> ⚠️ `01_CREATE_DATABASE.sql` видаляє й перестворює базу `HR_OLTP`, якщо вона вже існує.
