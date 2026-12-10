// Генератор SSIS-проєкту HR_ETL (варіант 7 «Облік кадрів»).
// Будує пакети .dtsx через об'єктну модель SSIS, перевіряє їх (Validate)
// і зберігає у SSIS_Projects/HR_ETL; також збирає HR_ETL.ispac для DTExec.
// Запуск: HrEtlGenerator.exe <шлях до SSIS_Projects\HR_ETL>
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Microsoft.SqlServer.Dts.Runtime;
using Microsoft.SqlServer.Dts.Pipeline.Wrapper;
using Microsoft.SqlServer.Dts.Tasks.ExecuteSQLTask;
using Microsoft.SqlServer.Dts.Runtime.Enumerators.ADO;
using RW = Microsoft.SqlServer.Dts.Runtime.Wrapper;

namespace HrEtlGenerator
{
    class Program
    {
        static Application app = new Application();
        static string ProjectDir, DataDir;

        static int Main(string[] args)
        {
            ProjectDir = Path.GetFullPath(args.Length > 0 ? args[0] : ".");
            DataDir = Path.Combine(ProjectDir, "Data");
            Directory.CreateDirectory(Path.Combine(ProjectDir, "Checkpoints"));

            var packages = new List<Package>
            {
                BuildDimDate(),
                BuildDimensions(),
                BuildFactPayroll(),
                BuildFactVacation(),
                BuildFactMovement(),
                BuildMaster()
            };

            bool ok = true;
            foreach (var p in packages)
            {
                string file = Path.Combine(ProjectDir, p.Name + ".dtsx");
                app.SaveToXml(file, p, null);
                var ev = new Events();
                var r = p.Validate(null, null, ev, null);
                Console.WriteLine("{0,-22} {1}  (помилок: {2}, попереджень: {3})", p.Name, r, ev.Errors, ev.Warnings);
                if (r != DTSExecResult.Success && p.Name != "00_Master") ok = false;
            }

            string ispac = Path.Combine(ProjectDir, "bin", "Development", "HR_ETL.ispac");
            Directory.CreateDirectory(Path.GetDirectoryName(ispac));
            if (File.Exists(ispac)) File.Delete(ispac);
            using (Project proj = Project.CreateProject(ispac))
            {
                proj.Name = "HR_ETL";
                proj.ProtectionLevel = DTSProtectionLevel.DontSaveSensitive;
                foreach (var p in packages)
                {
                    // перечитуємо збережений файл (у ньому вже може бути Script Task, доданий скриптом)
                    proj.PackageItems.Add(p, p.Name + ".dtsx");
                }
                proj.Save();
            }
            Console.WriteLine("ISPAC: " + ispac);
            return ok ? 0 : 1;
        }

        // ================= спільне для всіх пакетів =================
        static Package NewPackage(string name, string description, out ConnectionManager oltp, out ConnectionManager dw)
        {
            var p = new Package { Name = name, Description = description, ProtectionLevel = DTSProtectionLevel.DontSaveSensitive };
            p.CreatorName = "Kursova NVBD, Variant 7";
            oltp = p.Connections.Add("OLEDB"); oltp.Name = "HR_OLTP"; oltp.ConnectionString = Db.OleDb("HR_OLTP");
            oltp.Description = "Джерело: OLTP-база обліку кадрів";
            dw = p.Connections.Add("OLEDB"); dw.Name = "HR_DW"; dw.ConnectionString = Db.OleDb("HR_DW");
            dw.Description = "Приймач: сховище даних";

            Cf.Var(p, "LogID", 0);
            Cf.Var(p, "RowsRead", 0);
            Cf.Var(p, "RowsInserted", 0);
            Cf.Var(p, "RowsUpdated", 0);
            Cf.Var(p, "RowsError", 0);

            // Журнал SSIS у таблиці dbo.sysssislog (HR_DW)
            LogProviderInfo lpi = app.LogProviderInfos.Cast<LogProviderInfo>().First(x => x.Name.Contains("SQL Server") && !x.Name.Contains("Profiler"));
            LogProvider lp = p.LogProviders.Add(lpi.CreationName);
            lp.Name = "Журнал SSIS (SQL Server)";
            lp.ConfigString = dw.Name;
            p.LoggingMode = DTSLoggingMode.Enabled;
            p.LoggingOptions.EventFilterKind = DTSEventFilterKind.Inclusion;
            p.LoggingOptions.EventFilter = new[] { "OnError", "OnWarning", "OnPreExecute", "OnPostExecute", "OnTaskFailed" };
            p.LoggingOptions.SelectedLogProviders.Add(lp);

            // Обробник подій OnError -> etl.EventLog + статус «Помилка» у etl.PackageLog
            var eh = (DtsEventHandler)p.EventHandlers.Add("OnError");
            Cf.SqlTask(eh, "Запис помилки в etl.EventLog", dw,
                "INSERT INTO etl.EventLog (PackageName, SourceName, EventType, ErrorCode, Message) VALUES (?, ?, N'OnError', ?, ?);\n" +
                "UPDATE etl.PackageLog SET Status = N'Помилка', EndTime = SYSDATETIME() WHERE LogID = ?;",
                parameters: new[] {
                    new[] { "System::PackageName", Cf.NVARCHAR }, new[] { "System::SourceName", Cf.NVARCHAR },
                    new[] { "System::ErrorCode", Cf.LONG }, new[] { "System::ErrorDescription", Cf.NVARCHAR },
                    new[] { "User::LogID", Cf.LONG } });
            return p;
        }

        static TaskHost LogStart(Package p, ConnectionManager dw)
        {
            return Cf.SqlTask(p, "Журнал: початок", dw, "EXEC etl.usp_LogStart @PackageName = ?, @ExecutionID = ?;",
                ResultSetType.ResultSetType_SingleRow,
                new[] { new[] { "System::PackageName", Cf.NVARCHAR }, new[] { "System::ExecutionInstanceGUID", Cf.NVARCHAR } },
                new[] { new[] { "LogID", "User::LogID" } });
        }

        static TaskHost LogEnd(Package p, ConnectionManager dw, bool withCounters = true)
        {
            if (!withCounters)
                return Cf.SqlTask(p, "Журнал: завершення", dw, "EXEC etl.usp_LogEnd @LogID = ?, @Status = N'Успішно';",
                    parameters: new[] { new[] { "User::LogID", Cf.LONG } });
            return Cf.SqlTask(p, "Журнал: завершення", dw,
                "EXEC etl.usp_LogEnd @LogID = ?, @Status = N'Успішно', @RowsRead = ?, @RowsInserted = ?, @RowsUpdated = ?;",
                parameters: new[] { new[] { "User::LogID", Cf.LONG }, new[] { "User::RowsRead", Cf.LONG },
                                    new[] { "User::RowsInserted", Cf.LONG }, new[] { "User::RowsUpdated", Cf.LONG } });
        }

        static Dictionary<string, string> Map(params string[] pairs)
        {
            var d = new Dictionary<string, string>();
            for (int i = 0; i < pairs.Length; i += 2) d[pairs[i]] = pairs[i + 1];
            return d;
        }

        // ================= 01_DimDate =================
        static Package BuildDimDate()
        {
            ConnectionManager oltp, dw;
            var p = NewPackage("01_DimDate", "Вимір «Календар»: генерація дат 2006–2026 і свята України з CSV-файлу", out oltp, out dw);
            Cf.Var(p, "DataFolder", DataDir);

            // Flat File -> ukraine_holidays.csv
            ConnectionManager ff = p.Connections.Add("FLATFILE");
            ff.Name = "Свята (CSV)";
            ff.Description = "Державні свята України, UTF-8, роздільник ;";
            ff.ConnectionString = Path.Combine(DataDir, "ukraine_holidays.csv");
            ff.Properties["Format"].SetValue(ff, "Delimited");
            ff.Properties["ColumnNamesInFirstDataRow"].SetValue(ff, true);
            ff.Properties["CodePage"].SetValue(ff, 65001);
            ff.Properties["Unicode"].SetValue(ff, false);
            ff.Properties["HeaderRowDelimiter"].SetValue(ff, "\r\n");
            var ffi = (RW.IDTSConnectionManagerFlatFile100)ff.InnerObject;
            string[] ffCols = { "HolidayDate", "HolidayName" };
            for (int i = 0; i < ffCols.Length; i++)
            {
                RW.IDTSConnectionManagerFlatFileColumn100 col = ffi.Columns.Add();
                col.ColumnType = "Delimited";
                col.ColumnDelimiter = i == ffCols.Length - 1 ? "\r\n" : ";";
                col.DataType = RW.DataType.DT_STR;
                col.ColumnWidth = i == 0 ? 10 : 200;
                col.MaximumWidth = col.ColumnWidth;
                col.TextQualified = false;
                ((RW.IDTSName100)col).Name = ffCols[i];
            }
            ff.SetExpression("ConnectionString", "@[User::DataFolder] + \"\\\\ukraine_holidays.csv\"");

            var start = LogStart(p, dw);
            var seq = Cf.Seq(p, "Завантаження календаря", "Дати, атрибути календаря та державні свята");
            var gen = Cf.SqlTask(seq, "Генерація дат 2006–2026", dw,
                "EXEC etl.usp_LoadDimDate @DateFrom = '2006-01-01', @DateTo = '2026-12-31';\nTRUNCATE TABLE stg.Holidays;");

            var df = new Df(seq, p, "Свята з CSV у stg.Holidays", "Flat File Source -> Data Conversion -> OLE DB Destination");
            var src = df.FlatFileSource("CSV: державні свята", ff);
            var conv = df.DataConversion("Перетворення типів", Df.Out(src),
                "HolidayDate", "HolidayDateValue", ColType.Date,
                "HolidayName", "HolidayNameUnicode", ColType.WStr(100));
            var rc = df.RowCount("Кількість свят", Df.Out(conv), "User::RowsRead");
            df.OleDbDestination("stg.Holidays", Df.Out(rc), dw, "[stg].[Holidays]",
                Map("HolidayDateValue", "HolidayDate", "HolidayNameUnicode", "HolidayName"));

            var apply = Cf.SqlTask(seq, "Позначити свята у DimDate", dw, "EXEC etl.usp_ApplyHolidays;",
                ResultSetType.ResultSetType_SingleRow, results: new[] { new[] { "UpdatedRows", "User::RowsUpdated" } });
            Cf.Chain(seq, gen, df.Host, apply);

            var cnt = Cf.SqlTask(p, "Підрахунок рядків", dw, "SELECT COUNT(*) AS Cnt FROM dbo.DimDate;",
                ResultSetType.ResultSetType_SingleRow, results: new[] { new[] { "Cnt", "User::RowsInserted" } });
            var end = LogEnd(p, dw);
            Cf.Chain(p, start, seq, cnt, end);
            return p;
        }

        // ================= 02_Dimensions =================
        static Package BuildDimensions()
        {
            ConnectionManager oltp, dw;
            var p = NewPackage("02_Dimensions", "Виміри: відділи, посади, типи відпусток, причини звільнення (SCD 1) і працівники (SCD 2)", out oltp, out dw);
            var start = LogStart(p, dw);

            // ---------- Довідники (SCD Type 1) ----------
            var seq1 = Cf.Seq(p, "Довідники (SCD 1)", "Відділи, посади, типи відпусток, причини звільнення");
            var clear = Cf.SqlTask(seq1, "Очистити stg", dw, "TRUNCATE TABLE stg.DepartmentChanges; TRUNCATE TABLE stg.PositionChanges; TRUNCATE TABLE stg.EmployeeChanges;");

            // Відділи
            var dfD = new Df(seq1, p, "DimDepartment", "Нові відділи — вставка, змінені — у stg для SCD1-оновлення");
            var sD = dfD.OleDbSource("OLTP: відділи з дирекціями", oltp,
                "SELECT d.DepartmentID, d.DepartmentCode, d.DepartmentName,\n" +
                "       COALESCE(p.DepartmentCode, d.DepartmentCode) AS DirectorateCode,\n" +
                "       COALESCE(p.DepartmentName, d.DepartmentName) AS DirectorateName,\n" +
                "       d.City, d.IsActive\n" +
                "FROM dbo.Departments d LEFT JOIN dbo.Departments p ON p.DepartmentID = d.ParentDepartmentID");
            var lD = dfD.Lookup("Пошук у DimDepartment", Df.Out(sD), dw, "HR_DW",
                "SELECT DepartmentID, DepartmentName AS OldName, DirectorateName AS OldDirectorate, City AS OldCity, IsActive AS OldIsActive FROM dbo.DimDepartment WHERE DepartmentID > 0",
                new[] { "DepartmentID", "DepartmentID" }, "OldName", "OldDirectorate", "OldCity", "OldIsActive");
            dfD.OleDbDestination("Нові відділи", Df.Out(lD, "Lookup No Match Output"), dw, "[dbo].[DimDepartment]");
            var csD = dfD.ConditionalSplit("Чи змінився відділ", Df.Out(lD, "Lookup Match Output"),
                "Змінено", "[DepartmentName] != [OldName] || [DirectorateName] != [OldDirectorate] || [City] != [OldCity] || [IsActive] != [OldIsActive]");
            dfD.OleDbDestination("Змінені відділи (stg)", Df.Out(csD, "Змінено"), dw, "[stg].[DepartmentChanges]");

            // Посади
            var dfP = new Df(seq1, p, "DimPosition", "Derived Column обчислює діапазон окладу");
            var sP = dfP.OleDbSource("OLTP: посади", oltp, "SELECT PositionID, PositionName, Category, MinSalary, MaxSalary FROM dbo.Positions");
            var dcP = dfP.DerivedColumn("Діапазон окладу", Df.Out(sP),
                "SalaryBand", ColType.WStr(30),
                "(DT_WSTR,30)([MaxSalary] < 20000 ? \"до 20 тис. грн\" : [MaxSalary] < 40000 ? \"20–40 тис. грн\" : [MaxSalary] < 70000 ? \"40–70 тис. грн\" : \"понад 70 тис. грн\")");
            var lP = dfP.Lookup("Пошук у DimPosition", Df.Out(dcP), dw, "HR_DW",
                "SELECT PositionID, PositionName AS OldName, Category AS OldCategory, MinSalary AS OldMin, MaxSalary AS OldMax FROM dbo.DimPosition WHERE PositionID > 0",
                new[] { "PositionID", "PositionID" }, "OldName", "OldCategory", "OldMin", "OldMax");
            dfP.OleDbDestination("Нові посади", Df.Out(lP, "Lookup No Match Output"), dw, "[dbo].[DimPosition]");
            var csP = dfP.ConditionalSplit("Чи змінилася посада", Df.Out(lP, "Lookup Match Output"),
                "Змінено", "[PositionName] != [OldName] || [Category] != [OldCategory] || [MinSalary] != [OldMin] || [MaxSalary] != [OldMax]");
            dfP.OleDbDestination("Змінені посади (stg)", Df.Out(csP, "Змінено"), dw, "[stg].[PositionChanges]");

            // Типи відпусток
            var dfV = new Df(seq1, p, "DimVacationType", "Довідник типів відпусток");
            var sV = dfV.OleDbSource("OLTP: типи відпусток", oltp, "SELECT VacationTypeID, TypeName, IsPaid, MaxDaysPerYear FROM dbo.VacationTypes");
            var dcV = dfV.DerivedColumn("Ознака оплати", Df.Out(sV),
                "PaidLabel", ColType.WStr(20), "(DT_WSTR,20)([IsPaid] ? \"Оплачувана\" : \"Неоплачувана\")");
            var lV = dfV.Lookup("Пошук у DimVacationType", Df.Out(dcV), dw, "HR_DW",
                "SELECT VacationTypeID FROM dbo.DimVacationType", new[] { "VacationTypeID", "VacationTypeID" });
            dfV.OleDbDestination("Нові типи відпусток", Df.Out(lV, "Lookup No Match Output"), dw, "[dbo].[DimVacationType]");

            // Причини звільнення
            var dfR = new Df(seq1, p, "DimTerminationReason", "Довідник причин звільнення");
            var sR = dfR.OleDbSource("OLTP: причини звільнення", oltp, "SELECT TerminationReasonID, ReasonName, IsVoluntary FROM dbo.TerminationReasons");
            var dcR = dfR.DerivedColumn("Ініціатор звільнення", Df.Out(sR),
                "VoluntaryLabel", ColType.WStr(30), "(DT_WSTR,30)([IsVoluntary] ? \"За власним бажанням\" : \"З ініціативи роботодавця\")");
            var lR = dfR.Lookup("Пошук у DimTerminationReason", Df.Out(dcR), dw, "HR_DW",
                "SELECT TerminationReasonID FROM dbo.DimTerminationReason", new[] { "TerminationReasonID", "TerminationReasonID" });
            dfR.OleDbDestination("Нові причини", Df.Out(lR, "Lookup No Match Output"), dw, "[dbo].[DimTerminationReason]");

            var applyDP = Cf.SqlTask(seq1, "SCD1: оновити відділи й посади", dw, "EXEC etl.usp_ApplyDepartmentPositionChanges;");
            Cf.Chain(seq1, clear, dfD.Host, dfP.Host, applyDP);
            Cf.Chain(seq1, clear, dfV.Host);
            Cf.Chain(seq1, clear, dfR.Host);

            // ---------- Працівники (SCD Type 2) ----------
            var seq2 = Cf.Seq(p, "Працівники (SCD 2)", "Очищення даних, SCD1 для атрибутів, SCD2 для міста");
            var dfE = new Df(seq2, p, "DimEmployee", "Очищення -> Lookup поточної версії -> Conditional Split (нові / SCD1 / SCD2)");
            var sE = dfE.OleDbSource("OLTP: працівники", oltp,
                "SELECT EmployeeID, PersonnelNumber, LastName, FirstName, MiddleName, Gender, BirthDate,\n" +
                "       Phone, Email, City, HireDate, TerminationDate\nFROM dbo.Employees");
            var rcE = dfE.RowCount("Прочитано працівників", Df.Out(sE), "User::RowsRead");
            var clean1 = dfE.DerivedColumn("Очищення даних (крок 1)", Df.Out(rcE),
                "FullName", ColType.WStr(160), "(DT_WSTR,160)(TRIM([LastName]) + \" \" + TRIM([FirstName]) + (ISNULL([MiddleName]) ? \"\" : \" \" + TRIM([MiddleName])))",
                "PhoneDigits", ColType.WStr(25), "(DT_WSTR,25)REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(TRIM((DT_WSTR,25)[Phone]),\"(\",\"\"),\")\",\"\"),\"-\",\"\"),\" \",\"\"),\"+\",\"\")",
                "EmailClean", ColType.WStr(120), "(DT_WSTR,120)LOWER(TRIM((DT_WSTR,120)[Email]))",
                "CityTrim", ColType.WStr(60), "(DT_WSTR,60)TRIM(REPLACE(TRIM(REPLACENULL([City],\"\")),\"м. \",\"\"))",
                "GenderName", ColType.WStr(10), "(DT_WSTR,10)((DT_WSTR,1)[Gender] == \"M\" ? \"Чоловік\" : \"Жінка\")",
                "AgeGroup", ColType.WStr(20),
                "(DT_WSTR,20)(DATEDIFF(\"yy\",[BirthDate],(DT_DBDATE)\"2025-12-31\") < 25 ? \"до 25 років\" : DATEDIFF(\"yy\",[BirthDate],(DT_DBDATE)\"2025-12-31\") < 35 ? \"25–34 роки\" : DATEDIFF(\"yy\",[BirthDate],(DT_DBDATE)\"2025-12-31\") < 45 ? \"35–44 роки\" : DATEDIFF(\"yy\",[BirthDate],(DT_DBDATE)\"2025-12-31\") < 55 ? \"45–54 роки\" : \"55 років і більше\")",
                "EmployeeStatus", ColType.WStr(20), "(DT_WSTR,20)(ISNULL([TerminationDate]) ? \"Працює\" : \"Звільнений\")");
            var clean2 = dfE.DerivedColumn("Очищення даних (крок 2)", Df.Out(clean1),
                "PhoneClean", ColType.WStr(20),
                "(DT_WSTR,20)(ISNULL([PhoneDigits]) ? NULL(DT_WSTR,20) : LEN([PhoneDigits]) == 10 ? \"+38\" + [PhoneDigits] : LEN([PhoneDigits]) == 12 ? \"+\" + [PhoneDigits] : NULL(DT_WSTR,20))",
                "CityClean", ColType.WStr(60),
                "(DT_WSTR,60)(LEN([CityTrim]) == 0 ? \"Невідомо\" : UPPER(SUBSTRING([CityTrim],1,1)) + LOWER(SUBSTRING([CityTrim],2,59)))");
            var lE = dfE.Lookup("Пошук поточної версії", Df.Out(clean2), dw, "HR_DW",
                "SELECT EmployeeID, FullName AS OldFullName, Phone AS OldPhone, Email AS OldEmail, City AS OldCity,\n" +
                "       EmployeeStatus AS OldStatus, TerminationDate AS OldTerminationDate\nFROM dbo.DimEmployee WHERE IsCurrent = 1",
                new[] { "EmployeeID", "EmployeeID" }, "OldFullName", "OldPhone", "OldEmail", "OldCity", "OldStatus", "OldTerminationDate");

            // Нові працівники
            var dcNew = dfE.DerivedColumn("Атрибути версії", Df.Out(lE, "Lookup No Match Output"),
                "ValidFrom", ColType.Date, "[HireDate]",
                "IsCurrent", ColType.Bool, "(DT_BOOL)1");
            var rcNew = dfE.RowCount("Нових працівників", Df.Out(dcNew), "User::RowsInserted");
            var empMap = Map("GenderName", "Gender", "PhoneClean", "Phone", "EmailClean", "Email", "CityClean", "City");
            dfE.OleDbDestination("DimEmployee (нові)", Df.Out(rcNew), dw, "[dbo].[DimEmployee]", empMap);

            // Існуючі: SCD2 (місто) / SCD1 (інші атрибути)
            var csE = dfE.ConditionalSplit("Тип зміни", Df.Out(lE, "Lookup Match Output"),
                "SCD2: змінилося місто", "[CityClean] != [OldCity]",
                "SCD1: змінилися атрибути",
                "[FullName] != [OldFullName] || REPLACENULL([PhoneClean],\"\") != REPLACENULL([OldPhone],\"\") || REPLACENULL([EmailClean],\"\") != REPLACENULL([OldEmail],\"\") || [EmployeeStatus] != [OldStatus] || REPLACENULL([TerminationDate],(DT_DBDATE)\"1900-01-01\") != REPLACENULL([OldTerminationDate],(DT_DBDATE)\"1900-01-01\")");
            var t2 = dfE.DerivedColumn("Позначка SCD2", Df.Out(csE, "SCD2: змінилося місто"), "ChangeType", ColType.UI1, "(DT_UI1)2");
            var t1 = dfE.DerivedColumn("Позначка SCD1", Df.Out(csE, "SCD1: змінилися атрибути"), "ChangeType", ColType.UI1, "(DT_UI1)1");
            var uaE = dfE.UnionAll("Усі зміни", new[] { Df.Out(t2), Df.Out(t1) },
                new[] { "EmployeeID", "ChangeType", "PersonnelNumber", "FullName", "GenderName", "BirthDate", "AgeGroup",
                        "PhoneClean", "EmailClean", "CityClean", "HireDate", "TerminationDate", "EmployeeStatus" });
            var rcUpd = dfE.RowCount("Змінених працівників", Df.Out(uaE), "User::RowsUpdated");
            dfE.OleDbDestination("stg.EmployeeChanges", Df.Out(rcUpd), dw, "[stg].[EmployeeChanges]", empMap);

            var applyE = Cf.SqlTask(seq2, "SCD1/SCD2: застосувати зміни", dw, "EXEC etl.usp_ApplyEmployeeChanges;");

            // Перевірка якості контактних даних
            var dfQ = new Df(seq2, p, "Перевірка якості контактів", "Працівники без телефону або e-mail -> etl.ErrorRows");
            var sQ = dfQ.OleDbSource("OLTP: неповні контакти", oltp,
                "SELECT PersonnelNumber, Phone, Email FROM dbo.Employees WHERE Phone IS NULL OR Email IS NULL");
            var csQ = dfQ.ConditionalSplit("Що саме відсутнє", Df.Out(sQ),
                "Без телефону", "ISNULL([Phone])",
                "Без e-mail", "ISNULL([Email])");
            dfQ.ErrorSink(dw, "dbo.Employees", "Якість даних",
                Df.Out(csQ, "Без телефону"), "(DT_WSTR,10)[PersonnelNumber]", "Не вказано номер телефону",
                Df.Out(csQ, "Без e-mail"), "(DT_WSTR,10)[PersonnelNumber]", "Не вказано e-mail");

            Cf.Chain(seq2, dfE.Host, applyE, dfQ.Host);

            var end = LogEnd(p, dw);
            Cf.Chain(p, start, seq1, seq2, end);
            return p;
        }

        // ================= 03_FactPayroll =================
        static Package BuildFactPayroll()
        {
            ConnectionManager oltp, dw;
            var p = NewPackage("03_FactPayroll", "Факт нарахувань: інкрементне завантаження по роках (Foreach Loop), агрегат ФОП", out oltp, out dw);
            Cf.Var(p, "LastAccrualID", 0L);
            Cf.Var(p, "MaxAccrualID", 0L);
            Cf.Var(p, "YearList", new object());
            Cf.Var(p, "Year", 2006);
            Cf.Var(p, "SqlSource", "",
                "\"SELECT AccrualID, EmployeeID, PeriodStart, DepartmentID, PositionID, WorkedDays, BaseAmount, BonusAmount, GrossAmount \" + " +
                "\"FROM dbo.PayrollAccruals WHERE AccrualID > \" + (DT_WSTR,20)@[User::LastAccrualID] + " +
                "\" AND AccrualID <= \" + (DT_WSTR,20)@[User::MaxAccrualID] + " +
                "\" AND PeriodStart >= '\" + (DT_WSTR,4)@[User::Year] + \"-01-01' AND PeriodStart < '\" + (DT_WSTR,4)(@[User::Year] + 1) + \"-01-01'\"");

            // Відновлення після збою: контрольні точки
            p.CheckpointFileName = Path.Combine(ProjectDir, "Checkpoints", "03_FactPayroll.chk");
            p.CheckpointUsage = DTSCheckpointUsage.IfExists;
            p.SaveCheckpoints = true;

            var start = LogStart(p, dw);
            var wm = Cf.SqlTask(p, "Водяний знак: останній AccrualID", dw,
                "SELECT LastLoadedID FROM etl.Watermark WHERE TableName = N'PayrollAccruals';",
                ResultSetType.ResultSetType_SingleRow, results: new[] { new[] { "LastLoadedID", "User::LastAccrualID" } });
            var mx = Cf.SqlTask(p, "Межа завантаження: максимальний AccrualID", oltp,
                "SELECT ISNULL(MAX(AccrualID), 0) AS MaxID FROM dbo.PayrollAccruals;",
                ResultSetType.ResultSetType_SingleRow, results: new[] { new[] { "MaxID", "User::MaxAccrualID" } });
            var years = Cf.SqlTask(p, "Список років для завантаження", oltp,
                "SELECT DISTINCT YEAR(PeriodStart) AS Yr FROM dbo.PayrollAccruals WHERE AccrualID > ? AND AccrualID <= ? ORDER BY Yr;",
                ResultSetType.ResultSetType_Rowset,
                new[] { new[] { "User::LastAccrualID", Cf.LARGE_INTEGER }, new[] { "User::MaxAccrualID", Cf.LARGE_INTEGER } },
                new[] { new[] { "0", "User::YearList" } });

            // Foreach Loop по роках
            var loop = (ForEachLoop)p.Executables.Add("STOCK:FOREACHLOOP");
            loop.Name = Cf.N("Цикл по роках");
            loop.Description = "Foreach ADO Enumerator по списку років; кожен рік — окрема транзакційна порція";
            ForEachEnumeratorInfo adoInfo = app.ForEachEnumeratorInfos.Cast<ForEachEnumeratorInfo>()
                .First(x => x.Name.Contains("ADO") && !x.Name.Contains("Schema"));
            ForEachEnumeratorHost eh = adoInfo.CreateNew();
            var ado = (ForEachADOEnumerator)eh.InnerObject;
            ado.DataObjectVariable = "User::YearList";
            ado.Type = ADOEnumerationType.EnumerateRowsInFirstTable;
            loop.ForEachEnumerator = eh;
            var vm = loop.VariableMappings.Add();
            vm.VariableName = "User::Year";
            vm.ValueIndex = 0;

            var del = Cf.SqlTask(loop, "Відновлення: видалити неповний рік", dw,
                "DELETE FROM dbo.FactPayroll WHERE AccrualID > ? AND AccrualID <= ? AND DateKey BETWEEN ? * 10000 + 101 AND ? * 10000 + 1231;",
                parameters: new[] { new[] { "User::LastAccrualID", Cf.LARGE_INTEGER }, new[] { "User::MaxAccrualID", Cf.LARGE_INTEGER },
                                    new[] { "User::Year", Cf.LONG }, new[] { "User::Year", Cf.LONG } });

            var df = new Df(loop, p, "Завантаження нарахувань за рік", "OLE DB Source (SQL зі змінної) -> Derived Column -> 3 x Lookup -> Conditional Split -> FactPayroll");
            var src = df.OleDbSource("OLTP: нарахування за рік", oltp, null, "User::SqlSource");
            var rcR = df.RowCount("Прочитано рядків", Df.Out(src), "User::RowsRead");
            var dc = df.DerivedColumn("Ключ дати та ознаки", Df.Out(rcR),
                "DateKey", ColType.I4, "(DT_I4)(YEAR([PeriodStart]) * 10000 + MONTH([PeriodStart]) * 100 + DAY([PeriodStart]))",
                "HasBonus", ColType.Bool, "(DT_BOOL)([BonusAmount] > 0)",
                "LoadLogID", ColType.I4, "@[User::LogID]");
            var lEmp = df.Lookup("Lookup: працівник", Df.Out(dc), dw, "HR_DW",
                "SELECT EmployeeID, EmployeeKey FROM dbo.DimEmployee WHERE IsCurrent = 1", new[] { "EmployeeID", "EmployeeID" }, "EmployeeKey");
            var lDep = df.Lookup("Lookup: відділ", Df.Out(lEmp, "Lookup Match Output"), dw, "HR_DW",
                "SELECT DepartmentID, DepartmentKey FROM dbo.DimDepartment", new[] { "DepartmentID", "DepartmentID" }, "DepartmentKey");
            var lPos = df.Lookup("Lookup: посада", Df.Out(lDep, "Lookup Match Output"), dw, "HR_DW",
                "SELECT PositionID, PositionKey FROM dbo.DimPosition", new[] { "PositionID", "PositionID" }, "PositionKey");
            var cs = df.ConditionalSplit("Перевірка коректності", Df.Out(lPos, "Lookup Match Output"),
                "Некоректні суми", "[WorkedDays] == 0 || [WorkedDays] > 31 || [BaseAmount] < 0 || [BonusAmount] < 0");
            var rcI = df.RowCount("Завантажено рядків", Df.Out(cs, "Інші рядки"), "User::RowsInserted");
            df.OleDbDestination("FactPayroll", Df.Out(rcI), dw, "[dbo].[FactPayroll]");
            df.ErrorSinkDirect(dw, "dbo.PayrollAccruals", "Помилка",
                Df.Out(lEmp, "Lookup No Match Output"), "(DT_WSTR,20)[AccrualID]", "Не знайдено працівника в DimEmployee",
                Df.Out(lDep, "Lookup No Match Output"), "(DT_WSTR,20)[AccrualID]", "Не знайдено відділ у DimDepartment",
                Df.Out(lPos, "Lookup No Match Output"), "(DT_WSTR,20)[AccrualID]", "Не знайдено посаду в DimPosition",
                Df.Out(cs, "Некоректні суми"), "(DT_WSTR,20)[AccrualID]", "Некоректні дні або суми нарахування");

            var add = Cf.SqlTask(loop, "Журнал: додати лічильники року", dw, "EXEC etl.usp_LogAddRows @LogID = ?, @RowsRead = ?, @RowsInserted = ?;",
                parameters: new[] { new[] { "User::LogID", Cf.LONG }, new[] { "User::RowsRead", Cf.LONG }, new[] { "User::RowsInserted", Cf.LONG } });
            Cf.Chain(loop, del, df.Host, add);

            var upd = Cf.SqlTask(p, "Водяний знак: зберегти", dw,
                "UPDATE etl.Watermark SET LastLoadedID = ?, LastLoadTime = SYSDATETIME() WHERE TableName = N'PayrollAccruals';",
                parameters: new[] { new[] { "User::MaxAccrualID", Cf.LARGE_INTEGER } });

            // Агрегат ФОП «відділ × місяць»
            var seqA = Cf.Seq(p, "Агрегат ФОП", "Перерахунок агрегату dbo.AggPayrollDepartmentMonth");
            var trunc = Cf.SqlTask(seqA, "Очистити агрегат", dw, "TRUNCATE TABLE dbo.AggPayrollDepartmentMonth;");
            var dfA = new Df(seqA, p, "Агрегування ФОП", "Aggregate: GROUP BY місяць, відділ; SUM, COUNT");
            var sA = dfA.OleDbSource("DW: факти нарахувань", dw, "SELECT DateKey, DepartmentKey, BaseAmount, BonusAmount, GrossAmount FROM dbo.FactPayroll");
            var agg = dfA.Aggregate("Сума по відділу і місяцю", Df.Out(sA),
                "DateKey", "DateKey", "0",
                "DepartmentKey", "DepartmentKey", "0",
                "*", "AccrualCountBig", "2",
                "BaseAmount", "BaseAmount", "4",
                "BonusAmount", "BonusAmount", "4",
                "GrossAmount", "GrossAmount", "4");
            var convA = dfA.DataConversion("Кількість у INT", Df.Out(agg), "AccrualCountBig", "AccrualCount", ColType.I4);
            dfA.OleDbDestination("AggPayrollDepartmentMonth", Df.Out(convA), dw, "[dbo].[AggPayrollDepartmentMonth]");
            Cf.Chain(seqA, trunc, dfA.Host);

            var end = LogEnd(p, dw, false);
            Cf.Chain(p, start, wm, mx, years, loop, upd, seqA, end);

            foreach (Executable e in p.Executables)
            {
                var ce = e as DtsContainer;
                if (ce != null) ce.FailPackageOnFailure = true;
            }
            return p;
        }

        // ================= 04_FactVacation =================
        static Package BuildFactVacation()
        {
            ConnectionManager oltp, dw;
            var p = NewPackage("04_FactVacation", "Факт відпусток: інкрементне завантаження за водяним знаком VacationID", out oltp, out dw);
            Cf.Var(p, "LastVacationID", 0);
            Cf.Var(p, "MaxVacationID", 0);
            Cf.Var(p, "RowsCancelled", 0);
            Cf.Var(p, "SqlSource", "",
                "\"SELECT v.VacationID, v.EmployeeID, v.VacationTypeID, v.StartDate, v.EndDate, v.DaysCount, v.Status, v.RequestDate, \" + " +
                "\"ISNULL(ph.DepartmentID, -1) AS DepartmentID, ISNULL(ph.PositionID, -1) AS PositionID \" + " +
                "\"FROM dbo.Vacations v OUTER APPLY (SELECT TOP (1) h.DepartmentID, h.PositionID FROM dbo.PositionHistory h \" + " +
                "\"WHERE h.EmployeeID = v.EmployeeID AND h.StartDate <= v.StartDate ORDER BY h.StartDate DESC) ph \" + " +
                "\"WHERE v.VacationID > \" + (DT_WSTR,12)@[User::LastVacationID] + \" AND v.VacationID <= \" + (DT_WSTR,12)@[User::MaxVacationID]");

            var start = LogStart(p, dw);
            var wm = Cf.SqlTask(p, "Водяний знак: останній VacationID", dw,
                "SELECT CAST(LastLoadedID AS INT) AS LastID FROM etl.Watermark WHERE TableName = N'Vacations';",
                ResultSetType.ResultSetType_SingleRow, results: new[] { new[] { "LastID", "User::LastVacationID" } });
            var mx = Cf.SqlTask(p, "Межа завантаження: максимальний VacationID", oltp,
                "SELECT ISNULL(MAX(VacationID), 0) AS MaxID FROM dbo.Vacations;",
                ResultSetType.ResultSetType_SingleRow, results: new[] { new[] { "MaxID", "User::MaxVacationID" } });
            var del = Cf.SqlTask(p, "Відновлення: видалити неповну порцію", dw,
                "DELETE FROM dbo.FactVacation WHERE VacationID > ? AND VacationID <= ?;",
                parameters: new[] { new[] { "User::LastVacationID", Cf.LONG }, new[] { "User::MaxVacationID", Cf.LONG } });

            var df = new Df(p, p, "Завантаження відпусток", "Conditional Split відкидає скасовані; Data Conversion; 4 x Lookup");
            var src = df.OleDbSource("OLTP: нові відпустки", oltp, null, "User::SqlSource");
            var rcR = df.RowCount("Прочитано рядків", Df.Out(src), "User::RowsRead");
            var cs = df.ConditionalSplit("Відбір за статусом", Df.Out(rcR), "Скасовані", "[Status] == \"Скасовано\"");
            df.RowCount("Скасовані (не завантажуються)", Df.Out(cs, "Скасовані"), "User::RowsCancelled");
            var conv = df.DataConversion("Перетворення типів", Df.Out(cs, "Інші рядки"), "DaysCount", "DaysCountSmall", ColType.I2);
            var dc = df.DerivedColumn("Ключі дат і показники", Df.Out(conv),
                "StartDateKey", ColType.I4, "(DT_I4)(YEAR([StartDate]) * 10000 + MONTH([StartDate]) * 100 + DAY([StartDate]))",
                "EndDateKey", ColType.I4, "(DT_I4)(YEAR([EndDate]) * 10000 + MONTH([EndDate]) * 100 + DAY([EndDate]))",
                "LeadDays", ColType.I2, "(DT_I2)DATEDIFF(\"dd\", [RequestDate], [StartDate])",
                "LoadLogID", ColType.I4, "@[User::LogID]");
            var lEmp = df.Lookup("Lookup: працівник", Df.Out(dc), dw, "HR_DW",
                "SELECT EmployeeID, EmployeeKey FROM dbo.DimEmployee WHERE IsCurrent = 1", new[] { "EmployeeID", "EmployeeID" }, "EmployeeKey");
            var lDep = df.Lookup("Lookup: відділ", Df.Out(lEmp, "Lookup Match Output"), dw, "HR_DW",
                "SELECT DepartmentID, DepartmentKey FROM dbo.DimDepartment", new[] { "DepartmentID", "DepartmentID" }, "DepartmentKey");
            var lPos = df.Lookup("Lookup: посада", Df.Out(lDep, "Lookup Match Output"), dw, "HR_DW",
                "SELECT PositionID, PositionKey FROM dbo.DimPosition", new[] { "PositionID", "PositionID" }, "PositionKey");
            var lTyp = df.Lookup("Lookup: тип відпустки", Df.Out(lPos, "Lookup Match Output"), dw, "HR_DW",
                "SELECT VacationTypeID, VacationTypeKey FROM dbo.DimVacationType", new[] { "VacationTypeID", "VacationTypeID" }, "VacationTypeKey");
            var rcI = df.RowCount("Завантажено рядків", Df.Out(lTyp, "Lookup Match Output"), "User::RowsInserted");
            df.OleDbDestination("FactVacation", Df.Out(rcI), dw, "[dbo].[FactVacation]",
                Map("DaysCountSmall", "DaysCount", "Status", "VacationStatus"));
            df.ErrorSinkDirect(dw, "dbo.Vacations", "Помилка",
                Df.Out(lEmp, "Lookup No Match Output"), "(DT_WSTR,12)[VacationID]", "Не знайдено працівника в DimEmployee",
                Df.Out(lDep, "Lookup No Match Output"), "(DT_WSTR,12)[VacationID]", "Не знайдено відділ у DimDepartment",
                Df.Out(lPos, "Lookup No Match Output"), "(DT_WSTR,12)[VacationID]", "Не знайдено посаду в DimPosition",
                Df.Out(lTyp, "Lookup No Match Output"), "(DT_WSTR,12)[VacationID]", "Не знайдено тип відпустки");

            var upd = Cf.SqlTask(p, "Водяний знак: зберегти", dw,
                "UPDATE etl.Watermark SET LastLoadedID = ?, LastLoadTime = SYSDATETIME() WHERE TableName = N'Vacations';",
                parameters: new[] { new[] { "User::MaxVacationID", Cf.LONG } });
            var end = Cf.SqlTask(p, "Журнал: завершення", dw,
                "EXEC etl.usp_LogEnd @LogID = ?, @Status = N'Успішно', @RowsRead = ?, @RowsInserted = ?, @RowsUpdated = ?;",
                parameters: new[] { new[] { "User::LogID", Cf.LONG }, new[] { "User::RowsRead", Cf.LONG },
                                    new[] { "User::RowsInserted", Cf.LONG }, new[] { "User::RowsCancelled", Cf.LONG } });
            Cf.Chain(p, start, wm, mx, del, df.Host, upd, end);
            return p;
        }

        // ================= 05_FactMovement =================
        static Package BuildFactMovement()
        {
            ConnectionManager oltp, dw;
            var p = NewPackage("05_FactMovement", "Факт кадрових рухів: повне перезавантаження (Union All двох джерел)", out oltp, out dw);
            var start = LogStart(p, dw);
            var trunc = Cf.SqlTask(p, "Повне перезавантаження: очистити факт", dw, "TRUNCATE TABLE dbo.FactEmployeeMovement;");

            var df = new Df(p, p, "Кадрові рухи", "Історія посад + звільнення -> Union All -> Derived Column -> 4 x Lookup");
            var s1 = df.OleDbSource("OLTP: історія посад", oltp,
                "SELECT h.EmployeeID, h.DepartmentID, h.PositionID, h.Salary, h.StartDate AS EventDate,\n" +
                "       CAST(h.ChangeReason AS NVARCHAR(30)) AS MovementType,\n" +
                "       CAST(CASE WHEN h.ChangeReason = N'Прийом' THEN 0\n" +
                "                 ELSE h.Salary - LAG(h.Salary, 1, h.Salary) OVER (PARTITION BY h.EmployeeID ORDER BY h.StartDate) END AS DECIMAL(12,2)) AS SalaryChange,\n" +
                "       CAST(0 AS TINYINT) AS TerminationReasonID\nFROM dbo.PositionHistory h");
            var s2 = df.OleDbSource("OLTP: звільнення", oltp,
                "SELECT e.EmployeeID, e.DepartmentID, e.PositionID, e.Salary, e.TerminationDate AS EventDate,\n" +
                "       CAST(N'Звільнення' AS NVARCHAR(30)) AS MovementType, CAST(0 AS DECIMAL(12,2)) AS SalaryChange,\n" +
                "       e.TerminationReasonID\nFROM dbo.Employees e WHERE e.TerminationDate IS NOT NULL");
            var ua = df.UnionAll("Об'єднання подій", new[] { Df.Out(s1), Df.Out(s2) },
                new[] { "EmployeeID", "DepartmentID", "PositionID", "Salary", "EventDate", "MovementType", "SalaryChange", "TerminationReasonID" });
            var rcR = df.RowCount("Прочитано подій", Df.Out(ua), "User::RowsRead");
            var dc = df.DerivedColumn("Ключ дати і зміна чисельності", Df.Out(rcR),
                "DateKey", ColType.I4, "(DT_I4)(YEAR([EventDate]) * 10000 + MONTH([EventDate]) * 100 + DAY([EventDate]))",
                "HeadcountChange", ColType.I2, "(DT_I2)([MovementType] == \"Прийом\" ? 1 : [MovementType] == \"Звільнення\" ? -1 : 0)",
                "LoadLogID", ColType.I4, "@[User::LogID]");
            var lEmp = df.Lookup("Lookup: працівник", Df.Out(dc), dw, "HR_DW",
                "SELECT EmployeeID, EmployeeKey FROM dbo.DimEmployee WHERE IsCurrent = 1", new[] { "EmployeeID", "EmployeeID" }, "EmployeeKey");
            var lDep = df.Lookup("Lookup: відділ", Df.Out(lEmp, "Lookup Match Output"), dw, "HR_DW",
                "SELECT DepartmentID, DepartmentKey FROM dbo.DimDepartment", new[] { "DepartmentID", "DepartmentID" }, "DepartmentKey");
            var lPos = df.Lookup("Lookup: посада", Df.Out(lDep, "Lookup Match Output"), dw, "HR_DW",
                "SELECT PositionID, PositionKey FROM dbo.DimPosition", new[] { "PositionID", "PositionID" }, "PositionKey");
            var lRsn = df.Lookup("Lookup: причина звільнення", Df.Out(lPos, "Lookup Match Output"), dw, "HR_DW",
                "SELECT TerminationReasonID, TerminationReasonKey FROM dbo.DimTerminationReason", new[] { "TerminationReasonID", "TerminationReasonID" }, "TerminationReasonKey");
            var rcI = df.RowCount("Завантажено подій", Df.Out(lRsn, "Lookup Match Output"), "User::RowsInserted");
            df.OleDbDestination("FactEmployeeMovement", Df.Out(rcI), dw, "[dbo].[FactEmployeeMovement]");
            string key = "(DT_WSTR,12)[EmployeeID] + \" / \" + [MovementType]";
            df.ErrorSinkDirect(dw, "dbo.PositionHistory + dbo.Employees", "Помилка",
                Df.Out(lEmp, "Lookup No Match Output"), key, "Не знайдено працівника в DimEmployee",
                Df.Out(lDep, "Lookup No Match Output"), key, "Не знайдено відділ у DimDepartment",
                Df.Out(lPos, "Lookup No Match Output"), key, "Не знайдено посаду в DimPosition",
                Df.Out(lRsn, "Lookup No Match Output"), key, "Не знайдено причину звільнення");

            var end = LogEnd(p, dw);
            Cf.Chain(p, start, trunc, df.Host, end);
            return p;
        }

        // ================= 00_Master =================
        static Package BuildMaster()
        {
            ConnectionManager oltp, dw;
            var p = NewPackage("00_Master", "Головний пакет: запускає всі пакети ETL у правильному порядку", out oltp, out dw);
            Cf.Var(p, "ReportFolder", Path.Combine(ProjectDir, "Reports"));
            var start = LogStart(p, dw);

            var seqD = Cf.Seq(p, "Виміри", "Спершу виміри — факти посилаються на їхні сурогатні ключі");
            var e1 = ExecPkg(seqD, "Пакет 01_DimDate", "01_DimDate.dtsx");
            var e2 = ExecPkg(seqD, "Пакет 02_Dimensions", "02_Dimensions.dtsx");
            Cf.Chain(seqD, e1, e2);

            var seqF = Cf.Seq(p, "Факти", "Спершу великий факт нарахувань, потім відпустки й кадрові рухи паралельно");
            var f3 = ExecPkg(seqF, "Пакет 03_FactPayroll", "03_FactPayroll.dtsx");
            var f4 = ExecPkg(seqF, "Пакет 04_FactVacation", "04_FactVacation.dtsx");
            var f5 = ExecPkg(seqF, "Пакет 05_FactMovement", "05_FactMovement.dtsx");
            Cf.Chain(seqF, f3, f4);
            Cf.Chain(seqF, f3, f5);

            var report = ScriptTaskBuilder.AddReportTask(p, "Звіт ETL і звірка даних");
            var end = LogEnd(p, dw, false);
            Cf.Chain(p, start, seqD, seqF, report, end);
            return p;
        }

        static TaskHost ExecPkg(IDTSSequence parent, string name, string packageFile)
        {
            var th = (TaskHost)parent.Executables.Add("STOCK:ExecutePackageTask");
            th.Name = Cf.N(name);
            th.Description = "Execute Package Task (посилання на пакет проєкту)";
            th.Properties["UseProjectReference"].SetValue(th, true);
            th.Properties["PackageName"].SetValue(th, packageFile);
            return th;
        }
    }

    class Events : DefaultEvents
    {
        public int Errors, Warnings;
        public override bool OnError(DtsObject source, int errorCode, string subComponent, string description, string helpFile, int helpContext, string idofInterfaceWithError)
        {
            Errors++;
            Console.WriteLine("   ПОМИЛКА [{0}] {1}", subComponent, description);
            return false;
        }
        public override void OnWarning(DtsObject source, int warningCode, string subComponent, string description, string helpFile, int helpContext, string idofInterfaceWithError)
        {
            Warnings++;
            if (Warnings <= 5) Console.WriteLine("   попередження [{0}] {1}", subComponent, description);
        }
    }
}
