// Допоміжні методи для побудови пакетів SSIS через об'єктну модель
// Microsoft.SqlServer.Dts.Runtime (ManagedDTS) і Pipeline Wrapper (SQL Server 2022, v16).
using System;
using System.Collections.Generic;
using System.Data;
using System.Data.SqlClient;
using System.Linq;
using System.Text.RegularExpressions;
using Microsoft.SqlServer.Dts.Runtime;
using Microsoft.SqlServer.Dts.Pipeline.Wrapper;
using Microsoft.SqlServer.Dts.Tasks.ExecuteSQLTask;
using RW = Microsoft.SqlServer.Dts.Runtime.Wrapper;

namespace HrEtlGenerator
{
    public class ColType
    {
        public RW.DataType Dt; public int Len, Prec, Scale, CodePage;
        public ColType(RW.DataType dt, int len = 0, int prec = 0, int scale = 0, int cp = 0)
        { Dt = dt; Len = len; Prec = prec; Scale = scale; CodePage = cp; }
        public static ColType WStr(int len) { return new ColType(RW.DataType.DT_WSTR, len); }
        public static readonly ColType I4 = new ColType(RW.DataType.DT_I4);
        public static readonly ColType I2 = new ColType(RW.DataType.DT_I2);
        public static readonly ColType UI1 = new ColType(RW.DataType.DT_UI1);
        public static readonly ColType Bool = new ColType(RW.DataType.DT_BOOL);
        public static readonly ColType Date = new ColType(RW.DataType.DT_DBDATE);
    }

    public static class Db
    {
        public static string Server = @".\LOCALHOST";
        public static string OleDb(string db)
        {
            return "Data Source=" + Server + ";Initial Catalog=" + db +
                   ";Provider=MSOLEDBSQL.1;Integrated Security=SSPI;Use Encryption for Data=False;Auto Translate=False;Application Name=HR_ETL;";
        }
        public static string Sql(string db)
        {
            return "Data Source=" + Server + ";Initial Catalog=" + db + ";Integrated Security=SSPI;TrustServerCertificate=True";
        }

        // Метадані результату запиту -> типи SSIS (для Lookup)
        public static Dictionary<string, ColType> Schema(string db, string sql)
        {
            var res = new Dictionary<string, ColType>(StringComparer.OrdinalIgnoreCase);
            using (var cn = new SqlConnection(Sql(db)))
            {
                cn.Open();
                using (var cmd = new SqlCommand(sql, cn))
                using (var rd = cmd.ExecuteReader(CommandBehavior.SchemaOnly))
                {
                    DataTable t = rd.GetSchemaTable();
                    foreach (DataRow r in t.Rows)
                    {
                        string name = (string)r["ColumnName"];
                        string type = ((string)r["DataTypeName"]).ToLowerInvariant();
                        int size = Convert.ToInt32(r["ColumnSize"]);
                        int prec = Convert.ToInt32(r["NumericPrecision"]);
                        int scale = Convert.ToInt32(r["NumericScale"]);
                        res[name] = Map(type, size, prec, scale);
                    }
                }
            }
            return res;
        }

        static ColType Map(string t, int size, int prec, int scale)
        {
            switch (t)
            {
                case "int": return new ColType(RW.DataType.DT_I4);
                case "bigint": return new ColType(RW.DataType.DT_I8);
                case "smallint": return new ColType(RW.DataType.DT_I2);
                case "tinyint": return new ColType(RW.DataType.DT_UI1);
                case "bit": return new ColType(RW.DataType.DT_BOOL);
                case "decimal":
                case "numeric": return new ColType(RW.DataType.DT_NUMERIC, 0, prec, scale);
                case "date": return new ColType(RW.DataType.DT_DBDATE);
                case "datetime2": return new ColType(RW.DataType.DT_DBTIMESTAMP2, 0, 0, scale);
                case "datetime": return new ColType(RW.DataType.DT_DBTIMESTAMP);
                case "nvarchar":
                case "nchar": return new ColType(RW.DataType.DT_WSTR, size);
                case "varchar":
                case "char": return new ColType(RW.DataType.DT_STR, size, 0, 0, 1251);
                case "uniqueidentifier": return new ColType(RW.DataType.DT_GUID);
                default: throw new Exception("Невідомий тип " + t);
            }
        }
    }

    public static class Cf
    {
        // ---------- Control flow ----------
        public static TaskHost SqlTask(IDTSSequence parent, string name, ConnectionManager cm, string sql,
                                       ResultSetType rs = ResultSetType.ResultSetType_None,
                                       string[][] parameters = null, string[][] results = null, string description = null)
        {
            var th = (TaskHost)parent.Executables.Add("STOCK:SQLTask");
            th.Name = N(name);
            th.Description = description ?? name;
            var t = (ExecuteSQLTask)th.InnerObject;
            t.Connection = cm.Name;
            t.SqlStatementSource = sql;
            t.ResultSetType = rs;
            if (parameters != null)
            {
                int i = 0;
                foreach (var p in parameters)
                {
                    // p = { variable, oledbType }
                    IDTSParameterBinding b = (IDTSParameterBinding)t.ParameterBindings.Add();
                    b.ParameterName = i.ToString();
                    b.DtsVariableName = p[0];
                    b.ParameterDirection = ParameterDirections.Input;
                    b.DataType = int.Parse(p[1]);
                    b.ParameterSize = -1;
                    i++;
                }
            }
            if (results != null)
            {
                foreach (var r in results)
                {
                    IDTSResultBinding rb = (IDTSResultBinding)t.ResultSetBindings.Add();
                    rb.ResultName = r[0];
                    rb.DtsVariableName = r[1];
                }
            }
            return th;
        }

        // Назви об'єктів SSIS не можуть містити / \ : [ ] . =
        public static string N(string s)
        {
            return s.Replace(":", " -").Replace(".", "_").Replace("/", "-").Replace("=", "-").Replace("[", "(").Replace("]", ")");
        }

        public const string LONG = "3", LARGE_INTEGER = "20", NVARCHAR = "130";

        public static void Chain(IDTSSequence parent, params Executable[] items)
        {
            for (int i = 1; i < items.Length; i++)
                parent.PrecedenceConstraints.Add(items[i - 1], items[i]);
        }

        public static Sequence Seq(IDTSSequence parent, string name, string description)
        {
            var s = (Sequence)parent.Executables.Add("STOCK:SEQUENCE");
            s.Name = N(name); s.Description = description;
            return s;
        }

        public static Variable Var(Package p, string name, object value, string expression = null)
        {
            var v = p.Variables.Add(name, false, "User", value);
            if (expression != null) { v.EvaluateAsExpression = true; v.Expression = expression; }
            return v;
        }
    }

    // ---------- Data flow ----------
    public class Df
    {
        public TaskHost Host;
        public MainPipe Pipe;
        readonly Package pkg;

        public Df(IDTSSequence parent, Package package, string name, string description)
        {
            pkg = package;
            Host = (TaskHost)parent.Executables.Add("STOCK:PipelineTask");
            Host.Name = Cf.N(name);
            Host.Description = description;
            Pipe = (MainPipe)Host.InnerObject;
            // Буфери 10 МБ / 20 000 рядків: на ПК з 8 ГБ ОЗП більші буфери спричиняють
            // скидання буферів на диск (DTS*.tmp) і різке падіння швидкості
            Host.Properties["DefaultBufferMaxRows"].SetValue(Host, 20000);
            Host.Properties["DefaultBufferSize"].SetValue(Host, 10 * 1024 * 1024);
        }

        IDTSComponentMetaData100 New(string classId, string name, out CManagedComponentWrapper w, string description = null)
        {
            var c = Pipe.ComponentMetaDataCollection.New();
            c.ComponentClassID = classId;
            w = c.Instantiate();
            w.ProvideComponentProperties();
            c.Name = Cf.N(name);
            c.Description = description ?? name;
            return c;
        }

        static void SetConn(IDTSComponentMetaData100 c, ConnectionManager cm)
        {
            c.RuntimeConnectionCollection[0].ConnectionManager = DtsConvert.GetExtendedInterface(cm);
            c.RuntimeConnectionCollection[0].ConnectionManagerID = cm.ID;
        }

        static void Refresh(CManagedComponentWrapper w)
        {
            w.AcquireConnections(null);
            w.ReinitializeMetaData();
            w.ReleaseConnections();
        }

        public static IDTSOutput100 Out(IDTSComponentMetaData100 c, string name = null)
        {
            foreach (IDTSOutput100 o in c.OutputCollection)
            {
                if (name == null && !o.IsErrorOut) return o;
                if (name != null && (o.Name == name || o.Name == Cf.N(name))) return o;
            }
            throw new Exception("Немає виходу " + name + " у " + c.Name);
        }

        public void Connect(IDTSOutput100 from, IDTSComponentMetaData100 to, int inputIndex = 0)
        {
            var path = Pipe.PathCollection.New();
            path.AttachPathAndPropagateNotifications(from, to.InputCollection[inputIndex]);
        }

        // Вибираємо лише ті вхідні колонки, на які посилаються вирази
        static Dictionary<string, int> SelectUsed(IDTSComponentMetaData100 c, CManagedComponentWrapper w, IEnumerable<string> expressions)
        {
            var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string e in expressions)
                foreach (Match m in Regex.Matches(e, @"(?<!@)\[([^\]]+)\]")) used.Add(m.Groups[1].Value);
            var map = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            IDTSInput100 inp = c.InputCollection[0];
            IDTSVirtualInput100 vi = inp.GetVirtualInput();
            foreach (IDTSVirtualInputColumn100 vc in vi.VirtualInputColumnCollection)
            {
                if (!used.Contains(vc.Name)) continue;
                w.SetUsageType(inp.ID, vi, vc.LineageID, DTSUsageType.UT_READONLY);
                map[vc.Name] = vc.LineageID;
            }
            return map;
        }

        // [Назва колонки] -> #LineageID (змінні @[User::X] не чіпаємо)
        static string ToLineage(string expr, Dictionary<string, int> map)
        {
            return Regex.Replace(expr, @"(?<!@)\[([^\]]+)\]", m =>
            {
                int id;
                if (!map.TryGetValue(m.Groups[1].Value, out id))
                    throw new Exception("Немає колонки " + m.Groups[1].Value + " у виразі " + expr);
                return "#" + id;
            });
        }

        // ---- Джерела ----
        public IDTSComponentMetaData100 OleDbSource(string name, ConnectionManager cm, string sql, string sqlVariable = null, string description = null)
        {
            CManagedComponentWrapper w;
            var c = New("Microsoft.OLEDBSource", name, out w, description);
            SetConn(c, cm);
            if (sqlVariable == null)
            {
                w.SetComponentProperty("AccessMode", 2);
                w.SetComponentProperty("SqlCommand", sql);
            }
            else
            {
                w.SetComponentProperty("AccessMode", 3);
                w.SetComponentProperty("SqlCommandVariable", sqlVariable);
            }
            Refresh(w);
            return c;
        }

        public IDTSComponentMetaData100 FlatFileSource(string name, ConnectionManager cm)
        {
            CManagedComponentWrapper w;
            var c = New("Microsoft.FlatFileSource", name, out w);
            SetConn(c, cm);
            w.SetComponentProperty("RetainNulls", true);
            Refresh(w);
            return c;
        }

        // ---- Перетворення ----
        public IDTSComponentMetaData100 DerivedColumn(string name, IDTSOutput100 upstream, params object[] cols)
        {
            // cols: (string назва, ColType тип, string вираз) * N
            CManagedComponentWrapper w;
            var c = New("Microsoft.DerivedColumn", name, out w);
            Connect(upstream, c);
            var exprs = new List<string>();
            for (int i = 0; i < cols.Length; i += 3) exprs.Add((string)cols[i + 2]);
            var map = SelectUsed(c, w, exprs);
            IDTSOutput100 o = Out(c);
            for (int i = 0; i < cols.Length; i += 3)
            {
                string colName = (string)cols[i];
                var t = (ColType)cols[i + 1];
                string expr = (string)cols[i + 2];
                IDTSOutputColumn100 oc = w.InsertOutputColumnAt(o.ID, o.OutputColumnCollection.Count, colName, "");
                oc.SetDataTypeProperties(t.Dt, t.Len, t.Prec, t.Scale, t.CodePage);
                try { w.SetOutputColumnProperty(o.ID, oc.ID, "Expression", ToLineage(expr, map)); w.SetOutputColumnProperty(o.ID, oc.ID, "FriendlyExpression", expr); }
                catch (Exception ex)
                {
                    var vi = c.InputCollection[0].GetVirtualInput();
                    string cols2 = string.Join(", ", vi.VirtualInputColumnCollection.Cast<IDTSVirtualInputColumn100>()
                        .Select(x => x.Name + ":" + x.DataType + "(" + x.Length + ")#" + x.LineageID));
                    throw new Exception("Вираз не прийнято: " + name + "." + colName + " = " + expr + "\nКолонки: " + cols2, ex);
                }
                w.SetOutputColumnProperty(o.ID, oc.ID, "FriendlyExpression", expr);
                oc.ErrorRowDisposition = DTSRowDisposition.RD_FailComponent;
                oc.TruncationRowDisposition = DTSRowDisposition.RD_FailComponent;
            }
            return c;
        }

        public IDTSComponentMetaData100 DataConversion(string name, IDTSOutput100 upstream, params object[] cols)
        {
            // cols: (string вхідна колонка, string нова назва, ColType) * N
            CManagedComponentWrapper w;
            var c = New("Microsoft.DataConvert", name, out w);
            Connect(upstream, c);
            IDTSInput100 inp = c.InputCollection[0];
            IDTSVirtualInput100 vi = inp.GetVirtualInput();
            IDTSOutput100 o = Out(c);
            for (int i = 0; i < cols.Length; i += 3)
            {
                string src = (string)cols[i], dst = (string)cols[i + 1];
                var t = (ColType)cols[i + 2];
                IDTSVirtualInputColumn100 vc = vi.VirtualInputColumnCollection.Cast<IDTSVirtualInputColumn100>().First(x => x.Name == src);
                w.SetUsageType(inp.ID, vi, vc.LineageID, DTSUsageType.UT_READONLY);
                IDTSOutputColumn100 oc = w.InsertOutputColumnAt(o.ID, o.OutputColumnCollection.Count, dst, "");
                w.SetOutputColumnDataTypeProperties(o.ID, oc.ID, t.Dt, t.Len, t.Prec, t.Scale, t.CodePage);
                w.SetOutputColumnProperty(o.ID, oc.ID, "SourceInputColumnLineageID", vc.LineageID);
                oc.ErrorRowDisposition = DTSRowDisposition.RD_FailComponent;
                oc.TruncationRowDisposition = DTSRowDisposition.RD_FailComponent;
            }
            return c;
        }

        public IDTSComponentMetaData100 ConditionalSplit(string name, IDTSOutput100 upstream, params string[] cases)
        {
            // cases: (назва виходу, вираз) * N; решта рядків — у вихід за замовчуванням
            CManagedComponentWrapper w;
            var c = New("Microsoft.ConditionalSplit", name, out w);
            Connect(upstream, c);
            var exprs = new List<string>();
            for (int i = 1; i < cases.Length; i += 2) exprs.Add(cases[i]);
            var map = SelectUsed(c, w, exprs);
            IDTSOutput100 def = c.OutputCollection.Cast<IDTSOutput100>().First(o => !o.IsErrorOut);
            for (int i = 0; i < cases.Length; i += 2)
            {
                IDTSOutput100 o = w.InsertOutput(DTSInsertPlacement.IP_BEFORE, def.ID);
                o.Name = Cf.N(cases[i]);
                o.Description = cases[i];
                w.SetOutputProperty(o.ID, "EvaluationOrder", i / 2);
                w.SetOutputProperty(o.ID, "FriendlyExpression", cases[i + 1]);
                w.SetOutputProperty(o.ID, "Expression", ToLineage(cases[i + 1], map));
            }
            def.Name = "Інші рядки";
            return c;
        }

        public IDTSComponentMetaData100 Lookup(string name, IDTSOutput100 upstream, ConnectionManager cm, string db, string refSql,
                                               string[] join, params string[] returns)
        {
            // join: (вхідна колонка, колонка довідника)*N;  returns: колонки довідника, що додаються в потік
            CManagedComponentWrapper w;
            var c = New("Microsoft.Lookup", name, out w);
            SetConn(c, cm);
            w.SetComponentProperty("SqlCommand", refSql);
            w.SetComponentProperty("CacheType", 0);        // Full cache
            w.SetComponentProperty("NoMatchBehavior", 1);  // перенаправляти у No Match Output
            Connect(upstream, c);
            Refresh(w);
            var schema = Db.Schema(db, refSql);
            IDTSInput100 inp = c.InputCollection[0];
            IDTSVirtualInput100 vi = inp.GetVirtualInput();
            for (int i = 0; i < join.Length; i += 2)
            {
                IDTSVirtualInputColumn100 vc = vi.VirtualInputColumnCollection.Cast<IDTSVirtualInputColumn100>().First(x => x.Name == join[i]);
                IDTSInputColumn100 ic = w.SetUsageType(inp.ID, vi, vc.LineageID, DTSUsageType.UT_READONLY);
                w.SetInputColumnProperty(inp.ID, ic.ID, "JoinToReferenceColumn", join[i + 1]);
            }
            IDTSOutput100 match = Out(c, "Lookup Match Output");
            foreach (string r in returns)
            {
                IDTSOutputColumn100 oc = w.InsertOutputColumnAt(match.ID, match.OutputColumnCollection.Count, r, "");
                w.SetOutputColumnProperty(match.ID, oc.ID, "CopyFromReferenceColumn", r);
                var t = schema[r];
                oc.SetDataTypeProperties(t.Dt, t.Len, t.Prec, t.Scale, t.CodePage);
            }
            return c;
        }

        public IDTSComponentMetaData100 RowCount(string name, IDTSOutput100 upstream, string variable)
        {
            CManagedComponentWrapper w;
            var c = New("Microsoft.RowCount", name, out w);
            w.SetComponentProperty("VariableName", variable);
            Connect(upstream, c);
            return c;
        }

        // Union All має зберігати один вільний («dangling») вхід, інакше другий вхід падає з DTS_E_BUFFERISEOR
        public static int UnionMode = 2;
        public IDTSComponentMetaData100 UnionAll(string name, IDTSOutput100[] upstreams, string[] columns)
        {
            CManagedComponentWrapper w;
            var c = New("Microsoft.UnionAll", name, out w);
            // після кожного приєднання Union All сам додає новий вільний вхід
            for (int i = 0; i < upstreams.Length; i++)
                Connect(upstreams[i], c, c.InputCollection.Count - 1);
            if ((UnionMode & 2) == 0)
                foreach (IDTSInput100 free in c.InputCollection.Cast<IDTSInput100>().Where(x => !x.IsAttached).ToList())
                    c.InputCollection.RemoveObjectByID(free.ID);
            foreach (IDTSInput100 free in c.InputCollection.Cast<IDTSInput100>().Where(x => !x.IsAttached)) free.Dangling = true;
            if ((UnionMode & 1) != 0)
                foreach (IDTSInput100 x in c.InputCollection) x.HasSideEffects = true;
            IDTSOutput100 o = Out(c);
            // Union All сам додає колонки першого входу — будуємо відображення заново
            o.OutputColumnCollection.RemoveAll();
            foreach (IDTSInput100 inp0 in c.InputCollection) inp0.InputColumnCollection.RemoveAll();
            // вихідні колонки — за типами першого входу
            var outCols = new Dictionary<string, IDTSOutputColumn100>();
            IDTSVirtualInput100 vi0 = c.InputCollection[0].GetVirtualInput();
            foreach (string col in columns)
            {
                IDTSVirtualInputColumn100 vc = vi0.VirtualInputColumnCollection.Cast<IDTSVirtualInputColumn100>().First(x => x.Name == col);
                IDTSOutputColumn100 oc = o.OutputColumnCollection.New();
                oc.Name = col;
                oc.SetDataTypeProperties(vc.DataType, vc.Length, vc.Precision, vc.Scale, vc.CodePage);
                outCols[col] = oc;
            }
            for (int i = 0; i < upstreams.Length; i++)
            {
                IDTSInput100 inp = c.InputCollection[i];
                if (!inp.IsAttached) continue;
                IDTSVirtualInput100 vi = inp.GetVirtualInput();
                foreach (string col in columns)
                {
                    IDTSVirtualInputColumn100 vc = vi.VirtualInputColumnCollection.Cast<IDTSVirtualInputColumn100>().First(x => x.Name == col);
                    IDTSInputColumn100 ic = w.SetUsageType(inp.ID, vi, vc.LineageID, DTSUsageType.UT_READONLY);
                    IDTSCustomProperty100 prop = null;
                    foreach (IDTSCustomProperty100 p in ic.CustomPropertyCollection)
                        if (p.Name == "OutputColumnLineageID") prop = p;
                    if (prop == null) { prop = ic.CustomPropertyCollection.New(); prop.Name = "OutputColumnLineageID"; }
                    prop.Value = outCols[col].LineageID;
                }
            }
            return c;
        }

        public IDTSComponentMetaData100 Aggregate(string name, IDTSOutput100 upstream, params string[] cols)
        {
            // cols: (вхідна колонка або "*", нова назва, тип агрегації) * N
            // типи: 0 = Group by, 1 = Count, 2 = Count all, 3 = Count distinct, 4 = Sum, 5 = Avg, 6 = Min, 7 = Max
            CManagedComponentWrapper w;
            var c = New("Microsoft.Aggregate", name, out w);
            Connect(upstream, c);
            IDTSInput100 inp = c.InputCollection[0];
            IDTSVirtualInput100 vi = inp.GetVirtualInput();
            IDTSOutput100 o = Out(c);
            for (int i = 0; i < cols.Length; i += 3)
            {
                string src = cols[i], dst = cols[i + 1];
                int agg = int.Parse(cols[i + 2]);
                IDTSOutputColumn100 oc = w.InsertOutputColumnAt(o.ID, o.OutputColumnCollection.Count, dst, "");
                if (src != "*")
                {
                    IDTSVirtualInputColumn100 vc = vi.VirtualInputColumnCollection.Cast<IDTSVirtualInputColumn100>().First(x => x.Name == src);
                    IDTSInputColumn100 ic = null;
                    foreach (IDTSInputColumn100 x in inp.InputColumnCollection) if (x.LineageID == vc.LineageID) ic = x;
                    if (ic == null) ic = w.SetUsageType(inp.ID, vi, vc.LineageID, DTSUsageType.UT_READONLY);
                    w.SetOutputColumnProperty(o.ID, oc.ID, "AggregationColumnId", vc.LineageID);
                }
                w.SetOutputColumnProperty(o.ID, oc.ID, "AggregationType", agg);
            }
            // Типи вихідних колонок компонент виводить сам
            w.ReinitializeMetaData();
            return c;
        }

        // ---- Приймач ----
        public IDTSComponentMetaData100 OleDbDestination(string name, IDTSOutput100 upstream, ConnectionManager cm, string table,
                                                         Dictionary<string, string> rename = null, bool fastLoad = true, string description = null)
        {
            CManagedComponentWrapper w;
            var c = New("Microsoft.OLEDBDestination", name, out w, description);
            SetConn(c, cm);
            w.SetComponentProperty("AccessMode", fastLoad ? 3 : 0);
            w.SetComponentProperty("OpenRowset", table);
            if (fastLoad)
            {
                w.SetComponentProperty("FastLoadKeepIdentity", false);
                w.SetComponentProperty("FastLoadKeepNulls", false);
                w.SetComponentProperty("FastLoadOptions", "TABLOCK,CHECK_CONSTRAINTS,ROWS_PER_BATCH = 100000");
                w.SetComponentProperty("FastLoadMaxInsertCommitSize", 100000);
            }
            Connect(upstream, c);
            Refresh(w);
            IDTSInput100 inp = c.InputCollection[0];
            IDTSVirtualInput100 vi = inp.GetVirtualInput();
            var byName = vi.VirtualInputColumnCollection.Cast<IDTSVirtualInputColumn100>()
                           .GroupBy(x => x.Name, StringComparer.OrdinalIgnoreCase).ToDictionary(g => g.Key, g => g.Last(), StringComparer.OrdinalIgnoreCase);
            // зворотне відображення: колонка таблиці -> колонка потоку
            var dstToSrc = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (rename != null) foreach (var kv in rename) dstToSrc[kv.Value] = kv.Key;
            foreach (IDTSExternalMetadataColumn100 ec in inp.ExternalMetadataColumnCollection)
            {
                string src;
                if (!dstToSrc.TryGetValue(ec.Name, out src))
                {
                    if (rename != null && rename.ContainsKey(ec.Name)) continue; // ця назва потоку вже йде в іншу колонку
                    src = ec.Name;
                }
                IDTSVirtualInputColumn100 vc;
                if (!byName.TryGetValue(src, out vc)) continue;
                IDTSInputColumn100 ic = w.SetUsageType(inp.ID, vi, vc.LineageID, DTSUsageType.UT_READONLY);
                w.MapInputColumn(inp.ID, ic.ID, ec.ID);
            }
            return c;
        }

        // ---- Типовий «приймач помилок»: кілька потоків -> Union All -> etl.ErrorRows ----
        // Варіант без Union All — для гілок помилок усередині великого потоку:
        // Union All, у який рідко надходять рядки, гальмує основний потік (зворотний тиск буферів)
        public void ErrorSinkDirect(ConnectionManager dw, string sourceTable, string errorType, params object[] branches)
        {
            for (int i = 0; i < branches.Length; i += 3)
            {
                string msg = (string)branches[i + 2];
                var dc = DerivedColumn("Помилка: " + msg, (IDTSOutput100)branches[i],
                    "SourceKey", ColType.WStr(100), "(DT_WSTR,100)(" + (string)branches[i + 1] + ")",
                    "ErrorMessage", ColType.WStr(400), "(DT_WSTR,400)\"" + msg + "\"",
                    "LogID", ColType.I4, "@[User::LogID]",
                    "PackageName", ColType.WStr(100), "(DT_WSTR,100)@[System::PackageName]",
                    "SourceTable", ColType.WStr(100), "(DT_WSTR,100)\"" + sourceTable + "\"",
                    "ErrorType", ColType.WStr(30), "(DT_WSTR,30)\"" + errorType + "\"");
                OleDbDestination("ErrorRows: " + msg, Out(dc), dw, "[etl].[ErrorRows]", null, false);
            }
        }

        public void ErrorSink(ConnectionManager dw, string sourceTable, string errorType, params object[] branches)
        {
            // branches: (IDTSOutput100 вихід, string вираз ключа, string повідомлення) * N
            var outs = new List<IDTSOutput100>();
            for (int i = 0; i < branches.Length; i += 3)
            {
                var dc = DerivedColumn("Опис помилки: " + ((string)branches[i + 2]), (IDTSOutput100)branches[i],
                    "ErrKey", ColType.WStr(100), "(DT_WSTR,100)(" + (string)branches[i + 1] + ")",
                    "ErrMsg", ColType.WStr(400), "(DT_WSTR,400)\"" + (string)branches[i + 2] + "\"");
                outs.Add(Out(dc));
            }
            var ua = UnionAll("Об'єднання помилок", outs.ToArray(), new[] { "ErrKey", "ErrMsg" });
            var meta = DerivedColumn("Атрибути аудиту", Out(ua),
                "LogID", ColType.I4, "@[User::LogID]",
                "PackageName", ColType.WStr(100), "(DT_WSTR,100)@[System::PackageName]",
                "SourceTable", ColType.WStr(100), "(DT_WSTR,100)\"" + sourceTable + "\"",
                "ErrorType", ColType.WStr(30), "(DT_WSTR,30)\"" + errorType + "\"");
            var rc = RowCount("Кількість помилок", Out(meta), "User::RowsError");
            OleDbDestination("etl.ErrorRows", Out(rc), dw, "[etl].[ErrorRows]",
                new Dictionary<string, string> { { "ErrKey", "SourceKey" }, { "ErrMsg", "ErrorMessage" } }, false);
        }
    }
}
