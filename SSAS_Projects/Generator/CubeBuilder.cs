// Варіант 7 «Облік кадрів» — генератор багатовимірної бази SSAS HR_OLAP (куб «Кадри»).
// Створює через AMO: джерело даних, представлення DSV, 6 вимірів з ієрархіями, куб з 4 групами мір,
// партиціями, агрегаціями, MDX-обчисленнями, KPI, перспективами та дією drill-through;
// розгортає базу на сервері, обробляє її і зберігає файли проєкту Visual Studio (.dwproj).
using System;
using System.Collections.Generic;
using System.Data;
using System.Data.OleDb;
using System.Data.SqlClient;
using System.IO;
using System.Linq;
using System.Text;
using System.Xml;
using System.Xml.Linq;
using Microsoft.AnalysisServices;

static class CubeBuilder
{
    const string Server = @".\LOCALHOST";
    const string DbName = "HR_OLAP";
    const string SqlConn = @"Data Source=.\LOCALHOST;Initial Catalog=HR_DW;Integrated Security=SSPI;TrustServerCertificate=True";
    const string OleConn = @"Provider=MSOLEDBSQL.1;Data Source=.\LOCALHOST;Initial Catalog=HR_DW;Integrated Security=SSPI;Use Encryption for Data=False";

    static Database db;
    static DataSourceView dsv;

    static int Main(string[] args)
    {
        string projectDir = args.Length > 0 ? args[0] : "HR_OLAP";
        bool process = !args.Contains("/noprocess");
        Console.OutputEncoding = Encoding.UTF8;
        var srv = new Microsoft.AnalysisServices.Server();
        srv.Connect(Server);
        try
        {
            var old = srv.Databases.FindByName(DbName);
            if (old != null) { Console.WriteLine("Видаляю стару базу " + DbName); old.Drop(); }

            db = new Database(DbName, DbName);
            db.Language = 1058;                 // українська
            db.Collation = "Ukrainian_CI_AS";
            db.DataSourceImpersonationInfo = new ImpersonationInfo(ImpersonationMode.Default);
            srv.Databases.Add(db);

            BuildDataSource();
            BuildDsv();
            var dims = BuildDimensions();
            SetEstimatedCounts(dims);
            var cube = BuildCube(dims);

            Console.WriteLine("Розгортання структури на сервері...");
            db.Update(UpdateOptions.ExpandFull);

            DesignAggregations();

            if (process)
            {
                var t = DateTime.Now;
                Console.WriteLine("Обробка (ProcessFull)...");
                db.Process(ProcessType.ProcessFull);
                Console.WriteLine("Оброблено за {0:F0} с", (DateTime.Now - t).TotalSeconds);
                db.Backup("HR_OLAP.abf", true);      // резервна копія в каталозі Backup екземпляра SSAS
                Console.WriteLine("Резервну копію HR_OLAP.abf створено");
            }

            WriteProject(srv, projectDir);
            Console.WriteLine("Готово.");
            return 0;
        }
        catch (Exception ex)
        {
            Console.WriteLine("ПОМИЛКА: " + ex);
            return 1;
        }
        finally { srv.Disconnect(); }
    }

    // Оцінка кількості значень атрибутів — потрібна майстру агрегацій
    static void SetEstimatedCounts(Dictionary<string, Dimension> dims)
    {
        var keyRows = new Dictionary<string, long> {
            { "Date", 7670 }, { "Employee", 101000 }, { "Department", 32 }, { "Position", 80 },
            { "VacationType", 8 }, { "TerminationReason", 12 } };
        foreach (var kv in dims)
        {
            long keyCount = keyRows.ContainsKey(kv.Key) ? keyRows[kv.Key] : 100;
            foreach (DimensionAttribute a in kv.Value.Attributes)
            {
                long n;
                if (a.Usage == AttributeUsage.Key) n = keyCount;
                else if (kv.Key == "Date" && a.ID == "Year") n = 21;
                else if (kv.Key == "Date" && a.ID == "Quarter") n = 84;
                else if (kv.Key == "Date" && a.ID == "Month") n = 252;
                else n = Math.Min(keyCount, 20);
                a.EstimatedCount = n;
            }
        }
    }

    // Майстер агрегацій (Design Aggregations): довести оптимізацію дизайну до 30 % і більше
    static void DesignAggregations()
    {
        var cube = db.Cubes.FindByName("Кадри");
        var ad = cube.MeasureGroups.Find("Payroll").AggregationDesigns.Find("AggPayroll");
        ad.InitializeDesign();
        double opt = 0, storage = 0; long count = 0; bool fin = false;
        for (int i = 0; i < 200 && !fin && opt < 30.0; i++)
            ad.DesignAggregations(out opt, out storage, out count, out fin);
        ad.FinalizeDesign();
        db.Update(UpdateOptions.ExpandFull);   // зберегти згенеровані агрегації на сервері
        Console.WriteLine("Дизайн агрегацій: оптимізація {0:F1} %, агрегацій {1}", opt, count);
    }

    // ---------------------------------------------------------------- джерело і DSV
    static void BuildDataSource()
    {
        var ds = new RelationalDataSource("HR_DW", "HR_DW");
        ds.ConnectionString = OleConn;
        ds.ImpersonationInfo = new ImpersonationInfo(ImpersonationMode.ImpersonateServiceAccount);
        db.DataSources.Add(ds);
    }

    static readonly string[] Tables = {
        "DimDate", "DimDepartment", "DimPosition", "DimEmployee", "DimVacationType", "DimTerminationReason",
        "FactPayroll", "FactVacation", "FactEmployeeMovement" };

    static string T(string table) { return "dbo_" + table; }

    static void BuildDsv()
    {
        dsv = db.DataSourceViews.Add("HR_DW", "HR_DW");
        dsv.DataSourceID = "HR_DW";
        var schema = new DataSet("HR_DW");
        using (var cn = new SqlConnection(SqlConn))
        {
            cn.Open();
            foreach (var t in Tables)
            {
                var dt = new DataTable(T(t));
                new SqlDataAdapter("SELECT * FROM dbo." + t, cn).FillSchema(dt, SchemaType.Source);
                dt.TableName = T(t);
                dt.ExtendedProperties["TableType"] = "Table";
                dt.ExtendedProperties["DbSchemaName"] = "dbo";
                dt.ExtendedProperties["DbTableName"] = t;
                dt.ExtendedProperties["FriendlyName"] = t;
                foreach (DataColumn c in dt.Columns)
                {
                    c.ExtendedProperties["DbColumnName"] = c.ColumnName;
                    c.ExtendedProperties["FriendlyName"] = c.ColumnName;
                    c.AutoIncrement = false; c.ReadOnly = false;
                }
                schema.Tables.Add(dt);
            }
        }
        // Іменовані обчислення (named calculations)
        Calc(schema, "DimDate", "DateLabel", typeof(string), 10, "CONVERT(nchar(10), FullDate, 104)");
        Calc(schema, "DimDate", "YearLabel", typeof(string), 10, "CAST([Year] AS nvarchar(4)) + N' рік'");
        Calc(schema, "DimDate", "MonthLabel", typeof(string), 30, "MonthName + N' ' + CAST([Year] AS nvarchar(4))");
        Calc(schema, "DimDate", "DayTypeLabel", typeof(string), 20,
             "CASE WHEN IsHoliday = 1 THEN N'Святковий' WHEN IsWeekend = 1 THEN N'Вихідний' ELSE N'Робочий' END");
        Calc(schema, "DimEmployee", "EmployeeLabel", typeof(string), 200, "FullName + N' (' + PersonnelNumber + N')'");
        Calc(schema, "DimEmployee", "VersionLabel", typeof(string), 20,
             "CASE WHEN IsCurrent = 1 THEN N'Поточна' ELSE N'Історична' END");
        Calc(schema, "FactEmployeeMovement", "HireCount", typeof(int), -1,
             "CASE WHEN MovementType = N'Прийом' THEN 1 ELSE 0 END");
        Calc(schema, "FactEmployeeMovement", "TerminationCount", typeof(int), -1,
             "CASE WHEN MovementType = N'Звільнення' THEN 1 ELSE 0 END");
        Calc(schema, "FactEmployeeMovement", "CareerMoveCount", typeof(int), -1,
             "CASE WHEN MovementType IN (N'Підвищення', N'Переведення') THEN 1 ELSE 0 END");
        Calc(schema, "FactVacation", "PaidDays", typeof(int), -1,
             "CASE WHEN VacationTypeKey = 4 THEN 0 ELSE DaysCount END");

        // Зв'язки зірки
        Rel(schema, "FactPayroll", "DateKey", "DimDate", "DateKey");
        Rel(schema, "FactPayroll", "EmployeeKey", "DimEmployee", "EmployeeKey");
        Rel(schema, "FactPayroll", "DepartmentKey", "DimDepartment", "DepartmentKey");
        Rel(schema, "FactPayroll", "PositionKey", "DimPosition", "PositionKey");
        Rel(schema, "FactVacation", "StartDateKey", "DimDate", "DateKey");
        Rel(schema, "FactVacation", "EmployeeKey", "DimEmployee", "EmployeeKey");
        Rel(schema, "FactVacation", "DepartmentKey", "DimDepartment", "DepartmentKey");
        Rel(schema, "FactVacation", "PositionKey", "DimPosition", "PositionKey");
        Rel(schema, "FactVacation", "VacationTypeKey", "DimVacationType", "VacationTypeKey");
        Rel(schema, "FactEmployeeMovement", "DateKey", "DimDate", "DateKey");
        Rel(schema, "FactEmployeeMovement", "EmployeeKey", "DimEmployee", "EmployeeKey");
        Rel(schema, "FactEmployeeMovement", "DepartmentKey", "DimDepartment", "DepartmentKey");
        Rel(schema, "FactEmployeeMovement", "PositionKey", "DimPosition", "PositionKey");
        Rel(schema, "FactEmployeeMovement", "TerminationReasonKey", "DimTerminationReason", "TerminationReasonKey");
        dsv.Schema = schema;
    }

    static void Calc(DataSet s, string table, string name, Type type, int len, string expr)
    {
        var c = new DataColumn(name, type);
        if (len > 0) c.MaxLength = len;
        c.ExtendedProperties["DbColumnName"] = name;
        c.ExtendedProperties["FriendlyName"] = name;
        c.ExtendedProperties["ComputedColumnExpression"] = expr;
        c.ExtendedProperties["IsLogical"] = "True";
        s.Tables[T(table)].Columns.Add(c);
    }

    static void Rel(DataSet s, string fact, string fk, string dim, string pk)
    {
        var parent = s.Tables[T(dim)].Columns[pk];
        var child = s.Tables[T(fact)].Columns[fk];
        s.Relations.Add(new DataRelation(T(fact) + "_" + fk + "_" + T(dim), parent, child, false));
    }

    // ---------------------------------------------------------------- виміри
    static DataItem Col(string table, string col, OleDbType type, int size = -1)
    {
        var di = new DataItem(T(table), col, type);
        if (size > 0) di.DataSize = size;
        return di;
    }

    static DimensionAttribute Attr(Dimension d, string name, string id, string table,
        string keyCol, OleDbType keyType, string nameCol = null, int nameSize = 100, bool visible = true)
    {
        var a = d.Attributes.Add(name, id);
        a.KeyColumns.Add(Col(table, keyCol, keyType, keyType == OleDbType.WChar ? nameSize : -1));
        if (nameCol != null) a.NameColumn = Col(table, nameCol, OleDbType.WChar, nameSize);
        a.OrderBy = OrderBy.Name;
        a.AttributeHierarchyVisible = visible;
        return a;
    }

    static Dimension NewDim(string name, string id)
    {
        var d = db.Dimensions.Add(name, id);
        d.Source = new DataSourceViewBinding(dsv.ID);
        d.StorageMode = DimensionStorageMode.Molap;
        return d;
    }

    static void Level(Hierarchy h, string name, DimensionAttribute a) { h.Levels.Add(name).SourceAttributeID = a.ID; }

    static Dictionary<string, Dimension> BuildDimensions()
    {
        var dims = new Dictionary<string, Dimension>();

        // 1. Дата (часовий вимір): Рік → Квартал → Місяць → День
        var d = NewDim("Дата", "DimDate");
        d.Type = DimensionType.Time;
        var day = Attr(d, "День", "Date", "DimDate", "DateKey", OleDbType.Integer, "DateLabel", 10);
        day.Usage = AttributeUsage.Key; day.OrderBy = OrderBy.Key; day.Type = AttributeType.Date;
        var year = Attr(d, "Рік", "Year", "DimDate", "Year", OleDbType.SmallInt, "YearLabel", 10);
        year.OrderBy = OrderBy.Key; year.Type = AttributeType.Years;
        var quarter = d.Attributes.Add("Квартал", "Quarter");
        quarter.KeyColumns.Add(Col("DimDate", "Year", OleDbType.SmallInt));
        quarter.KeyColumns.Add(Col("DimDate", "Quarter", OleDbType.UnsignedTinyInt));
        quarter.NameColumn = Col("DimDate", "QuarterName", OleDbType.WChar, 20);
        quarter.OrderBy = OrderBy.Key; quarter.Type = AttributeType.Quarters;
        var month = d.Attributes.Add("Місяць", "Month");
        month.KeyColumns.Add(Col("DimDate", "Year", OleDbType.SmallInt));
        month.KeyColumns.Add(Col("DimDate", "Month", OleDbType.UnsignedTinyInt));
        month.NameColumn = Col("DimDate", "MonthLabel", OleDbType.WChar, 30);
        month.OrderBy = OrderBy.Key; month.Type = AttributeType.Months;
        var monthOfYear = Attr(d, "Місяць року", "MonthOfYear", "DimDate", "Month", OleDbType.UnsignedTinyInt, "MonthName", 20);
        monthOfYear.OrderBy = OrderBy.Key; monthOfYear.Type = AttributeType.MonthOfYear;
        var dow = Attr(d, "День тижня", "DayOfWeek", "DimDate", "DayOfWeek", OleDbType.UnsignedTinyInt, "DayName", 20);
        dow.OrderBy = OrderBy.Key;
        var dayType = Attr(d, "Тип дня", "DayType", "DimDate", "DayTypeLabel", OleDbType.WChar, null, 20);
        day.AttributeRelationships.Add(month.ID).RelationshipType = RelationshipType.Rigid;
        day.AttributeRelationships.Add(dow.ID).RelationshipType = RelationshipType.Rigid;
        day.AttributeRelationships.Add(dayType.ID);
        month.AttributeRelationships.Add(quarter.ID).RelationshipType = RelationshipType.Rigid;
        month.AttributeRelationships.Add(monthOfYear.ID).RelationshipType = RelationshipType.Rigid;
        quarter.AttributeRelationships.Add(year.ID).RelationshipType = RelationshipType.Rigid;
        var cal = d.Hierarchies.Add("Календар", "Calendar");
        Level(cal, "Рік", year); Level(cal, "Квартал", quarter); Level(cal, "Місяць", month); Level(cal, "День", day);
        dims["Date"] = d;

        // 2. Відділ: Дирекція → Відділ, Місто
        d = NewDim("Відділ", "DimDepartment");
        var dep = Attr(d, "Відділ", "Department", "DimDepartment", "DepartmentKey", OleDbType.Integer, "DepartmentName", 150);
        dep.Usage = AttributeUsage.Key;
        var dir = Attr(d, "Дирекція", "Directorate", "DimDepartment", "DirectorateCode", OleDbType.WChar, "DirectorateName", 150);
        var depCity = Attr(d, "Місто відділу", "DepartmentCity", "DimDepartment", "City", OleDbType.WChar, null, 60);
        dep.AttributeRelationships.Add(dir.ID);
        dep.AttributeRelationships.Add(depCity.ID);
        var org = d.Hierarchies.Add("Структура", "Structure");
        Level(org, "Дирекція", dir); Level(org, "Відділ", dep);
        dims["Department"] = d;

        // 3. Посада: Категорія → Посада, Діапазон окладу
        d = NewDim("Посада", "DimPosition");
        var pos = Attr(d, "Посада", "Position", "DimPosition", "PositionKey", OleDbType.Integer, "PositionName", 100);
        pos.Usage = AttributeUsage.Key;
        var cat = Attr(d, "Категорія", "Category", "DimPosition", "Category", OleDbType.WChar, null, 20);
        var band = Attr(d, "Діапазон окладу", "SalaryBand", "DimPosition", "SalaryBand", OleDbType.WChar, null, 30);
        pos.AttributeRelationships.Add(cat.ID);
        pos.AttributeRelationships.Add(band.ID);
        var ph = d.Hierarchies.Add("Категорії посад", "PositionCategories");
        Level(ph, "Категорія", cat); Level(ph, "Посада", pos);
        dims["Position"] = d;

        // 4. Працівник (SCD 2): Стать → Вікова група → Працівник; Місто; Статус; Версія
        d = NewDim("Працівник", "DimEmployee");
        var emp = Attr(d, "Працівник", "Employee", "DimEmployee", "EmployeeKey", OleDbType.Integer, "EmployeeLabel", 200);
        emp.Usage = AttributeUsage.Key;
        var gender = Attr(d, "Стать", "Gender", "DimEmployee", "Gender", OleDbType.WChar, null, 10);
        var age = Attr(d, "Вікова група", "AgeGroup", "DimEmployee", "AgeGroup", OleDbType.WChar, null, 30);
        var city = Attr(d, "Місто проживання", "City", "DimEmployee", "City", OleDbType.WChar, null, 60);
        var status = Attr(d, "Статус", "Status", "DimEmployee", "EmployeeStatus", OleDbType.WChar, null, 20);
        var ver = Attr(d, "Версія запису", "Version", "DimEmployee", "VersionLabel", OleDbType.WChar, null, 20);
        foreach (var a in new[] { gender, age, city, status, ver }) emp.AttributeRelationships.Add(a.ID);
        var demo = d.Hierarchies.Add("Демографія", "Demography");
        Level(demo, "Стать", gender); Level(demo, "Вікова група", age);
        var geo = d.Hierarchies.Add("Географія", "Geography");
        Level(geo, "Місто", city); Level(geo, "Працівник", emp);
        dims["Employee"] = d;

        // 5. Тип відпустки: Оплачуваність → Тип
        d = NewDim("Тип відпустки", "DimVacationType");
        var vt = Attr(d, "Тип відпустки", "VacationType", "DimVacationType", "VacationTypeKey", OleDbType.Integer, "TypeName", 100);
        vt.Usage = AttributeUsage.Key;
        var paid = Attr(d, "Оплачуваність", "Paid", "DimVacationType", "PaidLabel", OleDbType.WChar, null, 20);
        vt.AttributeRelationships.Add(paid.ID);
        var vh = d.Hierarchies.Add("Види відпусток", "VacationKinds");
        Level(vh, "Оплачуваність", paid); Level(vh, "Тип", vt);
        dims["VacationType"] = d;

        // 6. Причина звільнення: Ініціатива → Причина
        d = NewDim("Причина звільнення", "DimTerminationReason");
        var tr = Attr(d, "Причина", "Reason", "DimTerminationReason", "TerminationReasonKey", OleDbType.Integer, "ReasonName", 100);
        tr.Usage = AttributeUsage.Key;
        var vol = Attr(d, "Ініціатива", "Initiative", "DimTerminationReason", "VoluntaryLabel", OleDbType.WChar, null, 40);
        tr.AttributeRelationships.Add(vol.ID);
        var th = d.Hierarchies.Add("Причини", "Reasons");
        Level(th, "Ініціатива", vol); Level(th, "Причина", tr);
        dims["TerminationReason"] = d;

        return dims;
    }

    // ---------------------------------------------------------------- куб
    static Measure Msr(MeasureGroup mg, string name, string id, string table, string col,
                       OleDbType type, AggregationFunction fn, string fmt, string folder)
    {
        var m = mg.Measures.Add(name, id);
        m.Source = Col(table, col, type);
        m.AggregateFunction = fn;
        m.FormatString = fmt;
        m.DisplayFolder = folder;
        return m;
    }

    static Measure CountMsr(MeasureGroup mg, string name, string id, string table, string folder)
    {
        var m = mg.Measures.Add(name, id);
        m.Source = new DataItem(new RowBinding(T(table)));
        m.Source.DataType = OleDbType.Integer;
        m.AggregateFunction = AggregationFunction.Count;
        m.FormatString = "#,##0";
        m.DisplayFolder = folder;
        return m;
    }

    static void Link(MeasureGroup mg, Dimension dim, string keyAttrId, string table, string fkCol)
    {
        var rd = new RegularMeasureGroupDimension(dim.ID);
        var ga = rd.Attributes.Add(keyAttrId);
        ga.Type = MeasureGroupAttributeType.Granularity;
        ga.KeyColumns.Add(Col(table, fkCol, OleDbType.Integer));
        mg.Dimensions.Add(rd);
    }

    static Cube BuildCube(Dictionary<string, Dimension> dims)
    {
        var cube = db.Cubes.Add("Кадри", "HR");
        cube.Source = new DataSourceViewBinding(dsv.ID);
        cube.StorageMode = StorageMode.Molap;
        cube.Language = 1058;
        foreach (var d in dims.Values) cube.Dimensions.Add(d.ID);

        // --- Нарахування (FactPayroll), 3 партиції за періодами
        var pay = cube.MeasureGroups.Add("Нарахування", "Payroll");
        pay.StorageMode = StorageMode.Molap;
        pay.EstimatedRows = 5900000;
        Msr(pay, "Фонд оплати праці", "GrossAmount", "FactPayroll", "GrossAmount", OleDbType.Currency, AggregationFunction.Sum, "#,##0.00", "Зарплата");
        Msr(pay, "Оклад нараховано", "BaseAmount", "FactPayroll", "BaseAmount", OleDbType.Currency, AggregationFunction.Sum, "#,##0.00", "Зарплата");
        Msr(pay, "Премії", "BonusAmount", "FactPayroll", "BonusAmount", OleDbType.Currency, AggregationFunction.Sum, "#,##0.00", "Зарплата");
        Msr(pay, "Відпрацьовано днів", "WorkedDays", "FactPayroll", "WorkedDays", OleDbType.Integer, AggregationFunction.Sum, "#,##0", "Зарплата");
        Msr(pay, "Максимальне нарахування", "MaxGross", "FactPayroll", "GrossAmount", OleDbType.Currency, AggregationFunction.Max, "#,##0.00", "Зарплата");
        Msr(pay, "Мінімальне нарахування", "MinGross", "FactPayroll", "GrossAmount", OleDbType.Currency, AggregationFunction.Min, "#,##0.00", "Зарплата");
        Msr(pay, "Середній оклад за періодами", "AvgBase", "FactPayroll", "BaseAmount", OleDbType.Currency, AggregationFunction.AverageOfChildren, "#,##0.00", "Зарплата");
        CountMsr(pay, "Кількість нарахувань", "PayrollCount", "FactPayroll", "Зарплата");
        Link(pay, dims["Date"], "Date", "FactPayroll", "DateKey");
        Link(pay, dims["Employee"], "Employee", "FactPayroll", "EmployeeKey");
        Link(pay, dims["Department"], "Department", "FactPayroll", "DepartmentKey");
        Link(pay, dims["Position"], "Position", "FactPayroll", "PositionKey");
        var periods = new[] { Tuple.Create(2006, 2012), Tuple.Create(2013, 2018), Tuple.Create(2019, 2026) };
        foreach (var p in periods)
        {
            var part = pay.Partitions.Add(string.Format("Нарахування {0}–{1}", p.Item1, p.Item2), string.Format("Payroll_{0}_{1}", p.Item1, p.Item2));
            part.Source = new QueryBinding("HR_DW", string.Format(
                "SELECT AccrualID, DateKey, EmployeeKey, DepartmentKey, PositionKey, WorkedDays, BaseAmount, BonusAmount, GrossAmount, HasBonus, LoadLogID " +
                "FROM dbo.FactPayroll WHERE DateKey BETWEEN {0}0101 AND {1}1231", p.Item1, p.Item2));
            part.StorageMode = StorageMode.Molap;   // зріз (slice) MOLAP-партиції сервер визначає автоматично
        }

        // --- Унікальні працівники (distinct count — окрема група мір)
        var uniq = cube.MeasureGroups.Add("Працівники з нарахуваннями", "PayrollEmployees");
        uniq.StorageMode = StorageMode.Molap;
        Msr(uniq, "Кількість працівників", "EmployeeCount", "FactPayroll", "EmployeeKey", OleDbType.Integer, AggregationFunction.DistinctCount, "#,##0", "Персонал");
        Link(uniq, dims["Date"], "Date", "FactPayroll", "DateKey");
        Link(uniq, dims["Employee"], "Employee", "FactPayroll", "EmployeeKey");
        Link(uniq, dims["Department"], "Department", "FactPayroll", "DepartmentKey");
        Link(uniq, dims["Position"], "Position", "FactPayroll", "PositionKey");
        var up = uniq.Partitions.Add("Працівники з нарахуваннями", "PayrollEmployees");
        up.Source = new DsvTableBinding(dsv.ID, T("FactPayroll"));

        // --- Відпустки (FactVacation) за датою початку
        var vac = cube.MeasureGroups.Add("Відпустки", "Vacation");
        vac.StorageMode = StorageMode.Molap;
        Msr(vac, "Днів відпустки", "VacationDays", "FactVacation", "DaysCount", OleDbType.Integer, AggregationFunction.Sum, "#,##0", "Відпустки");
        Msr(vac, "Оплачуваних днів", "PaidDays", "FactVacation", "PaidDays", OleDbType.Integer, AggregationFunction.Sum, "#,##0", "Відпустки");
        Msr(vac, "Днів від оформлення до початку", "LeadDays", "FactVacation", "LeadDays", OleDbType.Integer, AggregationFunction.Sum, "#,##0", "Відпустки");
        CountMsr(vac, "Кількість відпусток", "VacationCount", "FactVacation", "Відпустки");
        Link(vac, dims["Date"], "Date", "FactVacation", "StartDateKey");
        Link(vac, dims["Employee"], "Employee", "FactVacation", "EmployeeKey");
        Link(vac, dims["Department"], "Department", "FactVacation", "DepartmentKey");
        Link(vac, dims["Position"], "Position", "FactVacation", "PositionKey");
        Link(vac, dims["VacationType"], "VacationType", "FactVacation", "VacationTypeKey");
        var vp = vac.Partitions.Add("Відпустки", "Vacation");
        vp.Source = new DsvTableBinding(dsv.ID, T("FactVacation"));

        // --- Рух персоналу (FactEmployeeMovement)
        var mov = cube.MeasureGroups.Add("Рух персоналу", "Movement");
        mov.StorageMode = StorageMode.Molap;
        Msr(mov, "Прийнято", "Hires", "FactEmployeeMovement", "HireCount", OleDbType.Integer, AggregationFunction.Sum, "#,##0", "Персонал");
        Msr(mov, "Звільнено", "Terminations", "FactEmployeeMovement", "TerminationCount", OleDbType.Integer, AggregationFunction.Sum, "#,##0", "Персонал");
        Msr(mov, "Карʼєрні переміщення", "CareerMoves", "FactEmployeeMovement", "CareerMoveCount", OleDbType.Integer, AggregationFunction.Sum, "#,##0", "Персонал");
        Msr(mov, "Зміна чисельності", "HeadcountChange", "FactEmployeeMovement", "HeadcountChange", OleDbType.Integer, AggregationFunction.Sum, "#,##0", "Персонал");
        Msr(mov, "Зміна окладів", "SalaryChange", "FactEmployeeMovement", "SalaryChange", OleDbType.Currency, AggregationFunction.Sum, "#,##0.00", "Зарплата");
        CountMsr(mov, "Кількість кадрових подій", "MovementCount", "FactEmployeeMovement", "Персонал");
        Link(mov, dims["Date"], "Date", "FactEmployeeMovement", "DateKey");
        Link(mov, dims["Employee"], "Employee", "FactEmployeeMovement", "EmployeeKey");
        Link(mov, dims["Department"], "Department", "FactEmployeeMovement", "DepartmentKey");
        Link(mov, dims["Position"], "Position", "FactEmployeeMovement", "PositionKey");
        Link(mov, dims["TerminationReason"], "Reason", "FactEmployeeMovement", "TerminationReasonKey");
        var mp = mov.Partitions.Add("Рух персоналу", "Movement");
        mp.Source = new DsvTableBinding(dsv.ID, T("FactEmployeeMovement"));

        // --- Агрегації для групи «Нарахування»
        var ad = pay.AggregationDesigns.Add("Агрегації ФОП", "AggPayroll");
        foreach (MeasureGroupDimension md in pay.Dimensions) ad.Dimensions.Add(md.CubeDimensionID);
        AddAgg(ad, "Рік × Дирекція", new[] { "DimDate:Year", "DimDepartment:Directorate" });
        AddAgg(ad, "Місяць × Відділ", new[] { "DimDate:Month", "DimDepartment:Department" });
        AddAgg(ad, "Рік × Категорія посади", new[] { "DimDate:Year", "DimPosition:Category" });
        AddAgg(ad, "Квартал × Стать × Вікова група", new[] { "DimDate:Quarter", "DimEmployee:Gender", "DimEmployee:AgeGroup" });
        foreach (Partition p in pay.Partitions) p.AggregationDesignID = ad.ID;

        // --- MDX-обчислення, KPI, перспективи, дія
        var script = cube.MdxScripts.Add("MdxScript", "MdxScript");
        script.Commands.Add(new Command(MdxScriptText));
        BuildKpis(cube);
        BuildPerspectives(cube, dims);
        BuildAction(cube);
        return cube;
    }

    static void AddAgg(AggregationDesign ad, string name, string[] attrs)
    {
        var agg = ad.Aggregations.Add(name, "Agg" + ad.Aggregations.Count);
        foreach (AggregationDesignDimension dd in ad.Dimensions) agg.Dimensions.Add(dd.CubeDimensionID);
        foreach (var a in attrs)
        {
            var parts = a.Split(':');
            agg.Dimensions[parts[0]].Attributes.Add(parts[1]);
        }
    }

    const string MdxScriptText = @"CALCULATE;

/* 1. Середнє нарахування на одне нарахування (≈ середня місячна зарплата) */
CREATE MEMBER CURRENTCUBE.[Measures].[Середня зарплата]
 AS IIF([Measures].[Кількість нарахувань] = 0, NULL,
        [Measures].[Фонд оплати праці] / [Measures].[Кількість нарахувань]),
 FORMAT_STRING = '#,##0.00', VISIBLE = 1, DISPLAY_FOLDER = 'Зарплата', ASSOCIATED_MEASURE_GROUP = 'Нарахування';

/* 2. Частка премій у фонді оплати праці */
CREATE MEMBER CURRENTCUBE.[Measures].[Частка премій]
 AS IIF([Measures].[Фонд оплати праці] = 0, NULL,
        [Measures].[Премії] / [Measures].[Фонд оплати праці]),
 FORMAT_STRING = 'Percent', VISIBLE = 1, DISPLAY_FOLDER = 'Зарплата', ASSOCIATED_MEASURE_GROUP = 'Нарахування';

/* 3. ФОП наростаючим підсумком з початку року (YTD) */
CREATE MEMBER CURRENTCUBE.[Measures].[ФОП з початку року]
 AS Aggregate(PeriodsToDate([Дата].[Календар].[Рік], [Дата].[Календар].CurrentMember),
              [Measures].[Фонд оплати праці]),
 FORMAT_STRING = '#,##0.00', VISIBLE = 1, DISPLAY_FOLDER = 'Часовий аналіз', ASSOCIATED_MEASURE_GROUP = 'Нарахування';

/* 4. ФОП за аналогічний період попереднього року */
CREATE MEMBER CURRENTCUBE.[Measures].[ФОП минулого року]
 AS ([Measures].[Фонд оплати праці],
     ParallelPeriod([Дата].[Календар].[Рік], 1, [Дата].[Календар].CurrentMember)),
 FORMAT_STRING = '#,##0.00', VISIBLE = 1, DISPLAY_FOLDER = 'Часовий аналіз', ASSOCIATED_MEASURE_GROUP = 'Нарахування';

/* 5. Приріст ФОП до попереднього року, % */
CREATE MEMBER CURRENTCUBE.[Measures].[Приріст ФОП]
 AS IIF(IsEmpty([Measures].[ФОП минулого року]) OR [Measures].[ФОП минулого року] = 0, NULL,
        ([Measures].[Фонд оплати праці] - [Measures].[ФОП минулого року]) / [Measures].[ФОП минулого року]),
 FORMAT_STRING = 'Percent', VISIBLE = 1, DISPLAY_FOLDER = 'Часовий аналіз', ASSOCIATED_MEASURE_GROUP = 'Нарахування';

/* 6. Чисельність на кінець періоду = накопичена зміна чисельності від початку історії */
CREATE MEMBER CURRENTCUBE.[Measures].[Чисельність на кінець періоду]
 AS Aggregate(PeriodsToDate([Дата].[Календар].[(All)], [Дата].[Календар].CurrentMember),
              [Measures].[Зміна чисельності]),
 FORMAT_STRING = '#,##0', VISIBLE = 1, DISPLAY_FOLDER = 'Персонал', ASSOCIATED_MEASURE_GROUP = 'Рух персоналу';

/* 7. Плинність кадрів = звільнені / чисельність на кінець періоду */
CREATE MEMBER CURRENTCUBE.[Measures].[Плинність кадрів]
 AS IIF([Measures].[Чисельність на кінець періоду] <= 0, NULL,
        [Measures].[Звільнено] / [Measures].[Чисельність на кінець періоду]),
 FORMAT_STRING = 'Percent', VISIBLE = 1, DISPLAY_FOLDER = 'Персонал', ASSOCIATED_MEASURE_GROUP = 'Рух персоналу';

/* 8. Середня тривалість відпустки, днів */
CREATE MEMBER CURRENTCUBE.[Measures].[Середня тривалість відпустки]
 AS IIF([Measures].[Кількість відпусток] = 0, NULL,
        [Measures].[Днів відпустки] / [Measures].[Кількість відпусток]),
 FORMAT_STRING = '#,##0.0', VISIBLE = 1, DISPLAY_FOLDER = 'Відпустки', ASSOCIATED_MEASURE_GROUP = 'Відпустки';

/* 9. Частка відділу у ФОП своєї дирекції (частка від батьківського рівня ієрархії) */
CREATE MEMBER CURRENTCUBE.[Measures].[Частка у ФОП дирекції]
 AS IIF([Відділ].[Структура].CurrentMember.Level.Ordinal < 2, NULL,
        [Measures].[Фонд оплати праці] /
        ([Measures].[Фонд оплати праці], [Відділ].[Структура].CurrentMember.Parent)),
 FORMAT_STRING = 'Percent', VISIBLE = 1, DISPLAY_FOLDER = 'Зарплата', ASSOCIATED_MEASURE_GROUP = 'Нарахування';

/* 10. Ранг відділу за ФОП серед відділів своєї дирекції */
CREATE MEMBER CURRENTCUBE.[Measures].[Ранг відділу за ФОП]
 AS IIF([Відділ].[Структура].CurrentMember.Level.Ordinal < 2, NULL,
        Rank([Відділ].[Структура].CurrentMember,
             Order([Відділ].[Структура].CurrentMember.Siblings, [Measures].[Фонд оплати праці], BDESC),
             [Measures].[Фонд оплати праці])),
 FORMAT_STRING = '#,##0', VISIBLE = 1, DISPLAY_FOLDER = 'Зарплата', ASSOCIATED_MEASURE_GROUP = 'Нарахування';

/* 10а. Ковзне середнє ФОП за 3 періоди (Moving Average) */
CREATE MEMBER CURRENTCUBE.[Measures].[Ковзне середнє ФОП, 3 періоди]
 AS Avg(LastPeriods(3, [Дата].[Календар].CurrentMember), [Measures].[Фонд оплати праці]),
 FORMAT_STRING = '#,##0.00', VISIBLE = 1, DISPLAY_FOLDER = 'Часовий аналіз', ASSOCIATED_MEASURE_GROUP = 'Нарахування';

/* 11. Іменований набір: 5 відділів з найбільшим ФОП */
CREATE DYNAMIC SET CURRENTCUBE.[Топ-5 відділів за ФОП]
 AS TopCount([Відділ].[Відділ].[Відділ].Members, 5, [Measures].[Фонд оплати праці]),
 DISPLAY_FOLDER = 'Набори';

/* 12. Іменований набір: останні 5 років */
CREATE SET CURRENTCUBE.[Останні 5 років]
 AS Tail(NonEmpty([Дата].[Рік].[Рік].Members, [Measures].[Фонд оплати праці]), 5),
 DISPLAY_FOLDER = 'Набори';

/* Область (SCOPE): на рівні дня плинність не показуємо — вона має сенс лише для місяця і вище */
SCOPE ([Measures].[Плинність кадрів], [Дата].[Календар].[День].Members);
    THIS = NULL;
END SCOPE;
";

    static void BuildKpis(Cube cube)
    {
        var k = cube.Kpis.Add("Плинність кадрів", "KpiTurnover");
        k.Description = "Річна плинність: звільнені / чисельність. Ціль — не більше 12 %.";
        k.AssociatedMeasureGroupID = "Movement";
        k.DisplayFolder = "Кадрові KPI";
        k.Value = "[Measures].[Плинність кадрів]";
        k.Goal = "0.12";
        k.Status = "CASE WHEN IsEmpty(KPIValue(\"Плинність кадрів\")) THEN NULL " +
                   "WHEN KPIValue(\"Плинність кадрів\") <= KPIGoal(\"Плинність кадрів\") THEN 1 " +
                   "WHEN KPIValue(\"Плинність кадрів\") <= KPIGoal(\"Плинність кадрів\") * 1.25 THEN 0 ELSE -1 END";
        k.Trend = "IIF(IsEmpty(([Measures].[Плинність кадрів], ParallelPeriod([Дата].[Календар].[Рік], 1, [Дата].[Календар].CurrentMember))), 0, " +
                  "IIF(KPIValue(\"Плинність кадрів\") < ([Measures].[Плинність кадрів], ParallelPeriod([Дата].[Календар].[Рік], 1, [Дата].[Календар].CurrentMember)), 1, -1))";
        k.StatusGraphic = "Traffic Light";
        k.TrendGraphic = "Standard Arrow";

        var g = cube.Kpis.Add("Зростання ФОП", "KpiPayrollGrowth");
        g.Description = "Приріст фонду оплати праці до попереднього року. Ціль — 10 % (індексація).";
        g.AssociatedMeasureGroupID = "Payroll";
        g.DisplayFolder = "Фінансові KPI";
        g.Value = "[Measures].[Приріст ФОП]";
        g.Goal = "0.10";
        g.Status = "CASE WHEN IsEmpty(KPIValue(\"Зростання ФОП\")) THEN NULL " +
                   "WHEN KPIValue(\"Зростання ФОП\") >= KPIGoal(\"Зростання ФОП\") THEN 1 " +
                   "WHEN KPIValue(\"Зростання ФОП\") >= 0 THEN 0 ELSE -1 END";
        g.Trend = "IIF(IsEmpty(KPIValue(\"Зростання ФОП\")), 0, IIF(KPIValue(\"Зростання ФОП\") > 0, 1, -1))";
        g.StatusGraphic = "Gauge - Ascending";
        g.TrendGraphic = "Standard Arrow";

        var v = cube.Kpis.Add("Використання відпусток", "KpiVacationUsage");
        v.Description = "Середня тривалість відпустки. Ціль — 12 днів (щорічна відпустка ділиться на 2 частини).";
        v.AssociatedMeasureGroupID = "Vacation";
        v.DisplayFolder = "Кадрові KPI";
        v.Value = "[Measures].[Середня тривалість відпустки]";
        v.Goal = "12";
        v.Status = "CASE WHEN IsEmpty(KPIValue(\"Використання відпусток\")) THEN NULL " +
                   "WHEN KPIValue(\"Використання відпусток\") >= KPIGoal(\"Використання відпусток\") THEN 1 " +
                   "WHEN KPIValue(\"Використання відпусток\") >= KPIGoal(\"Використання відпусток\") * 0.75 THEN 0 ELSE -1 END";
        v.StatusGraphic = "Shapes";
    }

    static void AddPerspectiveDim(Perspective p, Dimension d)
    {
        var pd = p.Dimensions.Add(d.ID);
        foreach (DimensionAttribute a in d.Attributes) pd.Attributes.Add(a.ID);
        foreach (Hierarchy h in d.Hierarchies) pd.Hierarchies.Add(h.ID);
    }

    static void AddPerspectiveMg(Perspective p, MeasureGroup mg)
    {
        var pm = p.MeasureGroups.Add(mg.ID);
        foreach (Measure m in mg.Measures) pm.Measures.Add(m.ID);
    }

    static void AddPerspectiveCalc(Perspective p, string name)
    {
        var c = p.Calculations.Add(name);
        c.Type = PerspectiveCalculationType.Member;
    }

    static void BuildPerspectives(Cube cube, Dictionary<string, Dimension> dims)
    {
        var fin = cube.Perspectives.Add("Фінанси", "Finance");
        foreach (var k in new[] { "Date", "Department", "Position", "Employee" }) AddPerspectiveDim(fin, dims[k]);
        AddPerspectiveMg(fin, cube.MeasureGroups["Payroll"]);
        foreach (var c in new[] { "Середня зарплата", "Частка премій", "ФОП з початку року", "ФОП минулого року", "Приріст ФОП", "Частка у ФОП дирекції", "Ранг відділу за ФОП" })
            AddPerspectiveCalc(fin, "[Measures].[" + c + "]");
        fin.Kpis.Add("KpiPayrollGrowth");

        var hr = cube.Perspectives.Add("Персонал", "Personnel");   // назва перспективи не повинна збігатися з назвою куба
        foreach (var k in new[] { "Date", "Department", "Position", "Employee", "VacationType", "TerminationReason" }) AddPerspectiveDim(hr, dims[k]);
        AddPerspectiveMg(hr, cube.MeasureGroups["Movement"]);
        AddPerspectiveMg(hr, cube.MeasureGroups["Vacation"]);
        AddPerspectiveMg(hr, cube.MeasureGroups["PayrollEmployees"]);
        foreach (var c in new[] { "Чисельність на кінець періоду", "Плинність кадрів", "Середня тривалість відпустки" })
            AddPerspectiveCalc(hr, "[Measures].[" + c + "]");
        hr.Kpis.Add("KpiTurnover");
        hr.Kpis.Add("KpiVacationUsage");
    }

    static void BuildAction(Cube cube)
    {
        var a = new DrillThroughAction("Деталі кадрових подій", "DrillMovement");
        a.Type = ActionType.DrillThrough;
        a.Caption = "Деталі кадрових подій";
        a.CaptionIsMdx = false;
        a.TargetType = ActionTargetType.Cells;
        a.Target = "MeasureGroupMeasures(\"Рух персоналу\")";
        a.Default = true;
        a.MaximumRows = 1000;
        a.Columns.Add(new CubeAttributeBinding(cube.ID, "DimDate", "Date", AttributeBindingType.Name));
        a.Columns.Add(new CubeAttributeBinding(cube.ID, "DimEmployee", "Employee", AttributeBindingType.Name));
        a.Columns.Add(new CubeAttributeBinding(cube.ID, "DimDepartment", "Department", AttributeBindingType.Name));
        a.Columns.Add(new CubeAttributeBinding(cube.ID, "DimPosition", "Position", AttributeBindingType.Name));
        a.Columns.Add(new CubeAttributeBinding(cube.ID, "DimTerminationReason", "Reason", AttributeBindingType.Name));
        a.Columns.Add(new MeasureBinding("Hires"));
        a.Columns.Add(new MeasureBinding("Terminations"));
        cube.Actions.Add(a);
    }

    // ---------------------------------------------------------------- файли проєкту Visual Studio
    static readonly XNamespace Ns = "http://schemas.microsoft.com/analysisservices/2003/engine";

    static void WriteProject(Microsoft.AnalysisServices.Server srv, string dir)
    {
        Directory.CreateDirectory(dir);
        var sb = new StringBuilder();
        using (var w = XmlWriter.Create(sb, new XmlWriterSettings { Indent = true }))
        {
            var scripter = new Scripter();
            scripter.ScriptCreate(new MajorObject[] { srv.Databases.FindByName(DbName) }, w, false);
        }
        var doc = XDocument.Parse(sb.ToString());
        var dbEl = doc.Descendants(Ns + "Database").First();
        var files = new List<Tuple<string, string, string>>(); // група, файл, залежність

        foreach (var ds in dbEl.Elements(Ns + "DataSources").Elements())
            files.Add(Save(dir, ds, ds.Element(Ns + "Name").Value + ".ds", "DataSources", null));
        foreach (var v in dbEl.Elements(Ns + "DataSourceViews").Elements())
            files.Add(Save(dir, v, v.Element(Ns + "Name").Value + ".dsv", "DataSourceViews", null));
        foreach (var d in dbEl.Elements(Ns + "Dimensions").Elements())
            files.Add(Save(dir, d, d.Element(Ns + "Name").Value + ".dim", "Dimensions", null));
        foreach (var c in dbEl.Elements(Ns + "Cubes").Elements())
        {
            string name = c.Element(Ns + "Name").Value;
            // .partitions — партиції та агрегації кожної групи мір
            var parts = new XElement(Ns + "Cube", new XElement(Ns + "ID", c.Element(Ns + "ID").Value));
            var pmgs = new XElement(Ns + "MeasureGroups");
            foreach (var mg in c.Element(Ns + "MeasureGroups").Elements(Ns + "MeasureGroup"))
            {
                var pmg = new XElement(Ns + "MeasureGroup", new XElement(Ns + "ID", mg.Element(Ns + "ID").Value));
                foreach (var tag in new[] { "Partitions", "AggregationDesigns" })
                {
                    var el = mg.Element(Ns + tag);
                    if (el != null) { el.Remove(); pmg.Add(el); }
                }
                pmgs.Add(pmg);
            }
            parts.Add(pmgs);
            files.Add(Save(dir, c, name + ".cube", "Cubes", name + ".partitions"));
            Save(dir, parts, name + ".partitions", null, null);
        }
        // .database
        var dbFile = new XElement(Ns + "Database");
        foreach (var tag in new[] { "ID", "Name", "Language", "Collation", "DataSourceImpersonationInfo" })
        {
            var el = dbEl.Element(Ns + tag);
            if (el != null) dbFile.Add(new XElement(el));
        }
        Save(dir, dbFile, DbName + ".database", null, null);
        WriteDwproj(dir, files);
        Console.WriteLine("Файли проєкту: " + Path.GetFullPath(dir));
    }

    static Tuple<string, string, string> Save(string dir, XElement el, string file, string group, string dep)
    {
        var root = new XElement(el);
        root.SetAttributeValue(XNamespace.Xmlns + "xsd", "http://www.w3.org/2001/XMLSchema");
        root.SetAttributeValue(XNamespace.Xmlns + "xsi", "http://www.w3.org/2001/XMLSchema-instance");
        root.SetAttributeValue(XNamespace.Xmlns + "dwd", "http://schemas.microsoft.com/DataWarehouse/Designer/1.0");
        var doc = new XDocument(new XDeclaration("1.0", "utf-8", null), root);
        using (var w = XmlWriter.Create(Path.Combine(dir, file), new XmlWriterSettings { Indent = true, Encoding = new UTF8Encoding(true) }))
            doc.Save(w);
        return Tuple.Create(group, file, dep);
    }

    static void WriteDwproj(string dir, List<Tuple<string, string, string>> files)
    {
        var sb = new StringBuilder();
        sb.AppendLine("<?xml version=\"1.0\" encoding=\"utf-8\"?>");
        sb.AppendLine("<Project xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xmlns:dwd=\"http://schemas.microsoft.com/DataWarehouse/Designer/1.0\">");
        sb.AppendLine("  <ProductVersion>16.0.21152.0</ProductVersion>");
        sb.AppendLine("  <SchemaVersion>9.0.2.10</SchemaVersion>");
        sb.AppendLine("  <Database>");
        sb.AppendLine("    <Name>" + DbName + ".database</Name>");
        sb.AppendLine("    <FullPath>" + DbName + ".database</FullPath>");
        sb.AppendLine("  </Database>");
        foreach (var g in new[] { "Cubes", "Dimensions", "DataSources", "DataSourceViews" })
        {
            sb.AppendLine("  <" + g + ">");
            foreach (var f in files.Where(x => x.Item1 == g))
            {
                sb.AppendLine("    <ProjectItem>");
                sb.AppendLine("      <Name>" + SecurityElementEscape(f.Item2) + "</Name>");
                sb.AppendLine("      <FullPath>" + SecurityElementEscape(f.Item2) + "</FullPath>");
                if (f.Item3 != null)
                {
                    sb.AppendLine("      <Dependencies>");
                    sb.AppendLine("        <ProjectItem>");
                    sb.AppendLine("          <Name>" + SecurityElementEscape(f.Item3) + "</Name>");
                    sb.AppendLine("          <FullPath>" + SecurityElementEscape(f.Item3) + "</FullPath>");
                    sb.AppendLine("        </ProjectItem>");
                    sb.AppendLine("      </Dependencies>");
                }
                sb.AppendLine("    </ProjectItem>");
            }
            sb.AppendLine("  </" + g + ">");
        }
        sb.AppendLine("  <Configurations>");
        sb.AppendLine("    <Configuration>");
        sb.AppendLine("      <Name>Development</Name>");
        sb.AppendLine("      <Options>");
        sb.AppendLine("        <ConnectionMappings>");
        sb.AppendLine("          <ConfigurationSetting>");
        sb.AppendLine("            <Id>HR_DW</Id>");
        sb.AppendLine("            <Name>HR_DW</Name>");
        sb.AppendLine("            <Value xsi:type=\"xsd:string\">" + SecurityElementEscape(OleConn) + "</Value>");
        sb.AppendLine("          </ConfigurationSetting>");
        sb.AppendLine("        </ConnectionMappings>");
        sb.AppendLine("      </Options>");
        sb.AppendLine("    </Configuration>");
        sb.AppendLine("  </Configurations>");
        sb.AppendLine("</Project>");
        File.WriteAllText(Path.Combine(dir, "HR_OLAP.dwproj"), sb.ToString(), new UTF8Encoding(true));

        var user = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\r\n" +
            "<AnalysisServicesUserConfiguration xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">\r\n" +
            "  <Configurations>\r\n    <Configuration>\r\n      <Name>Development</Name>\r\n      <Options>\r\n" +
            "        <TargetServer>.\\LOCALHOST</TargetServer>\r\n        <TargetDatabase>" + DbName + "</TargetDatabase>\r\n" +
            "        <StartObject>\r\n          <ObjectId></ObjectId>\r\n          <ObjectType>Current</ObjectType>\r\n        </StartObject>\r\n" +
            "      </Options>\r\n    </Configuration>\r\n  </Configurations>\r\n</AnalysisServicesUserConfiguration>\r\n";
        File.WriteAllText(Path.Combine(dir, "HR_OLAP.dwproj.user"), user, new UTF8Encoding(true));

        var sln = "\r\nMicrosoft Visual Studio Solution File, Format Version 12.00\r\n# Visual Studio Version 17\r\n" +
            "Project(\"{d2abab84-bf74-430a-b69e-9dc6d40dda17}\") = \"HR_OLAP\", \"HR_OLAP.dwproj\", \"{6F7E3C2A-1B4D-4E5F-9A8B-7C6D5E4F3A21}\"\r\nEndProject\r\n" +
            "Global\r\n\tGlobalSection(SolutionConfigurationPlatforms) = preSolution\r\n\t\tDevelopment|Default = Development|Default\r\n\tEndGlobalSection\r\n" +
            "\tGlobalSection(ProjectConfigurationPlatforms) = postSolution\r\n" +
            "\t\t{6F7E3C2A-1B4D-4E5F-9A8B-7C6D5E4F3A21}.Development|Default.ActiveCfg = Development\r\n" +
            "\t\t{6F7E3C2A-1B4D-4E5F-9A8B-7C6D5E4F3A21}.Development|Default.Build.0 = Development\r\n" +
            "\t\t{6F7E3C2A-1B4D-4E5F-9A8B-7C6D5E4F3A21}.Development|Default.Deploy.0 = Development\r\n" +
            "\tEndGlobalSection\r\nEndGlobal\r\n";
        File.WriteAllText(Path.Combine(dir, "HR_OLAP.sln"), sln, new UTF8Encoding(true));
    }

    static string SecurityElementEscape(string s) { return System.Security.SecurityElement.Escape(s); }
}
