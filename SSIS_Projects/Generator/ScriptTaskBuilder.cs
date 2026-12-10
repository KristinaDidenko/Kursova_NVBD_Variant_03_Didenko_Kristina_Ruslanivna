// Script Task (C#) для головного пакета: звіт про виконання ETL і звірка кількості рядків
// джерело ↔ сховище. Код скрипта компілюється тут же (CodeDom) і вбудовується в пакет
// разом із вихідним кодом, тож його можна відкрити в Visual Studio (Edit Script).
using System;
using System.CodeDom.Compiler;
using System.IO;
using Microsoft.CSharp;
using Microsoft.SqlServer.Dts.Runtime;
using Microsoft.SqlServer.Dts.Tasks.ScriptTask;
using Microsoft.SqlServer.VSTAHosting;

namespace HrEtlGenerator
{
    public static class ScriptTaskBuilder
    {
        const string GacMsil = @"C:\Windows\Microsoft.NET\assembly\GAC_MSIL\";
        const string V16 = @"\v4.0_16.0.0.0__89845dcd8080cc91\";

        public static TaskHost AddReportTask(IDTSSequence parent, string name)
        {
            var th = (TaskHost)parent.Executables.Add("STOCK:ScriptTask");
            th.Name = Cf.N(name);
            th.Description = "Script Task (C#): звіт про виконання ETL і звірка кількості рядків OLTP ↔ DW";
            var task = (ScriptTask)th.InnerObject;
            string proj = task.ScriptProjectName;               // ST_<guid>
            task.ScriptLanguage = VSTAScriptLanguages.GetDisplayName("CSharp");
            task.ReadOnlyVariables = "User::LogID,User::ReportFolder";
            task.ReadWriteVariables = "";

            string code = ScriptCode.Replace("ST_NAMESPACE", proj);
            byte[] dll = Compile(code, proj);

            VSTAScriptProjectStorage st = task.ScriptStorage;
            st.ScriptFiles["ScriptMain.cs"] = new VSTAScriptProjectStorage.VSTAScriptFile(VSTAScriptProjectStorage.Encoding.UTF8, code);
            st.ScriptFiles[@"Properties\AssemblyInfo.cs"] = new VSTAScriptProjectStorage.VSTAScriptFile(VSTAScriptProjectStorage.Encoding.UTF8,
                AssemblyInfo.Replace("ST_NAMESPACE", proj));
            st.ScriptFiles[proj + ".csproj"] = new VSTAScriptProjectStorage.VSTAScriptFile(VSTAScriptProjectStorage.Encoding.UTF8,
                Csproj.Replace("ST_NAMESPACE", proj).Replace("PROJECT_GUID", Guid.NewGuid().ToString().ToUpperInvariant()));
            st.AssemblyName = proj;
            st.AssemblyCode = dll;
            return th;
        }

        static byte[] Compile(string code, string asmName)
        {
            string dir = Path.Combine(Path.GetTempPath(), "HrEtlScript");
            Directory.CreateDirectory(dir);
            string outFile = Path.Combine(dir, asmName + ".dll");
            var prm = new CompilerParameters
            {
                GenerateExecutable = false,
                OutputAssembly = outFile,
                IncludeDebugInformation = false,
                CompilerOptions = "/optimize"
            };
            prm.ReferencedAssemblies.Add("System.dll");
            prm.ReferencedAssemblies.Add("System.Data.dll");
            prm.ReferencedAssemblies.Add("System.Xml.dll");
            prm.ReferencedAssemblies.Add(GacMsil + "Microsoft.SqlServer.ManagedDTS" + V16 + "Microsoft.SqlServer.ManagedDTS.dll");
            prm.ReferencedAssemblies.Add(GacMsil + "Microsoft.SqlServer.ScriptTask" + V16 + "Microsoft.SqlServer.ScriptTask.dll");
            using (var cp = new CSharpCodeProvider())
            {
                CompilerResults r = cp.CompileAssemblyFromSource(prm, code, AssemblyInfo.Replace("ST_NAMESPACE", asmName));
                if (r.Errors.HasErrors)
                {
                    foreach (CompilerError e in r.Errors) Console.WriteLine("  script: " + e);
                    throw new Exception("Не вдалося скомпілювати Script Task");
                }
            }
            return File.ReadAllBytes(outFile);
        }

        const string AssemblyInfo =
@"using System.Reflection;
using System.Runtime.InteropServices;

[assembly: AssemblyTitle(""ST_NAMESPACE"")]
[assembly: AssemblyDescription(""Звіт про виконання ETL (курсова НВБД, варіант 7)"")]
[assembly: AssemblyVersion(""1.0.0.0"")]
[assembly: ComVisible(false)]
";

        const string Csproj =
@"<?xml version=""1.0"" encoding=""utf-8""?>
<Project ToolsVersion=""15.0"" DefaultTargets=""Build"" xmlns=""http://schemas.microsoft.com/developer/msbuild/2003"">
  <PropertyGroup>
    <Configuration Condition="" '$(Configuration)' == '' "">Debug</Configuration>
    <Platform Condition="" '$(Platform)' == '' "">AnyCPU</Platform>
    <ProjectGuid>{PROJECT_GUID}</ProjectGuid>
    <OutputType>Library</OutputType>
    <RootNamespace>ST_NAMESPACE</RootNamespace>
    <AssemblyName>ST_NAMESPACE</AssemblyName>
    <TargetFrameworkVersion>v4.7</TargetFrameworkVersion>
    <ProjectTypeGuids>{30D016F9-3734-4E33-A861-5E7D899E18F3};{FAE04EC0-301F-11D3-BF4B-00C04F79EFBC}</ProjectTypeGuids>
  </PropertyGroup>
  <PropertyGroup Condition="" '$(Configuration)|$(Platform)' == 'Debug|AnyCPU' "">
    <DebugSymbols>true</DebugSymbols>
    <DebugType>full</DebugType>
    <Optimize>false</Optimize>
    <OutputPath>bin\Debug\</OutputPath>
  </PropertyGroup>
  <PropertyGroup Condition="" '$(Configuration)|$(Platform)' == 'Release|AnyCPU' "">
    <Optimize>true</Optimize>
    <OutputPath>bin\Release\</OutputPath>
  </PropertyGroup>
  <ItemGroup>
    <Reference Include=""Microsoft.SqlServer.ManagedDTS, Version=16.0.0.0, Culture=neutral, PublicKeyToken=89845dcd8080cc91"" />
    <Reference Include=""Microsoft.SqlServer.ScriptTask, Version=16.0.0.0, Culture=neutral, PublicKeyToken=89845dcd8080cc91"" />
    <Reference Include=""System"" />
    <Reference Include=""System.Data"" />
    <Reference Include=""System.Xml"" />
  </ItemGroup>
  <ItemGroup>
    <Compile Include=""Properties\AssemblyInfo.cs"" />
    <Compile Include=""ScriptMain.cs"" />
  </ItemGroup>
  <Import Project=""$(MSBuildToolsPath)\Microsoft.CSharp.targets"" />
</Project>
";

        // ===================== Код Script Task =====================
        const string ScriptCode =
@"#region Простори імен
using System;
using System.Data;
using System.Data.OleDb;
using System.IO;
using System.Text;
using Microsoft.SqlServer.Dts.Runtime;
#endregion

namespace ST_NAMESPACE
{
    /// <summary>
    /// Звіт про виконання ETL: стан кожного пакета з etl.vw_LastRun, обсяг таблиць сховища,
    /// звірка кількості рядків джерела (HR_OLTP) і сховища (HR_DW).
    /// Результат — текстовий файл у папці User::ReportFolder і повідомлення в журнал SSIS.
    /// </summary>
    [Microsoft.SqlServer.Dts.Tasks.ScriptTask.SSISScriptTaskEntryPointAttribute]
    public partial class ScriptMain : Microsoft.SqlServer.Dts.Tasks.ScriptTask.VSTARTScriptObjectModelBase
    {
        public void Main()
        {
            bool fireAgain = true;
            try
            {
                string folder = Dts.Variables[""User::ReportFolder""].Value.ToString();
                string file = Path.Combine(folder, ""ETL_Report_"" + DateTime.Now.ToString(""yyyyMMdd_HHmmss"") + "".txt"");
                // Windows не дозволяє шляхи довші за 260 символів — тоді файл пишемо в %TEMP%
                if (file.Length >= 250) file = Path.Combine(Path.GetTempPath(), ""HR_ETL_Reports"", Path.GetFileName(file));
                Directory.CreateDirectory(Path.GetDirectoryName(file));
                int problems = 0;

                var sb = new StringBuilder();
                sb.AppendLine(""ЗВІТ ПРО ВИКОНАННЯ ETL — сховище HR_DW (варіант 7 «Облік кадрів»)"");
                sb.AppendLine(""Дата: "" + DateTime.Now.ToString(""dd.MM.yyyy HH:mm:ss""));
                sb.AppendLine(new string('=', 90));

                using (var dw = new OleDbConnection(Dts.Connections[""HR_DW""].ConnectionString))
                using (var oltp = new OleDbConnection(Dts.Connections[""HR_OLTP""].ConnectionString))
                {
                    dw.Open();
                    oltp.Open();

                    sb.AppendLine();
                    sb.AppendLine(""1. Останнє виконання пакетів"");
                    sb.AppendLine(string.Format(""{0,-18}{1,-12}{2,12}{3,12}{4,12}{5,10}{6,10}"",
                        ""Пакет"", ""Статус"", ""Прочитано"", ""Вставлено"", ""Оновлено"", ""Помилки"", ""Сек.""));
                    using (var cmd = new OleDbCommand(
                        ""SELECT PackageName, Status, RowsRead, RowsInserted, RowsUpdated, RowsError, DurationSec "" +
                        ""FROM etl.vw_LastRun WHERE PackageName <> N'00_Master' ORDER BY PackageName"", dw))
                    using (var rd = cmd.ExecuteReader())
                        while (rd.Read())
                            sb.AppendLine(string.Format(""{0,-18}{1,-12}{2,12}{3,12}{4,12}{5,10}{6,10}"",
                                rd[0], rd[1], rd[2], rd[3], rd[4], rd[5], rd[6]));

                    sb.AppendLine();
                    sb.AppendLine(""2. Звірка кількості рядків: джерело -> сховище"");
                    problems += Check(sb, oltp, dw, ""Працівники -> DimEmployee (поточні версії)"",
                        ""SELECT COUNT_BIG(*) FROM dbo.Employees"",
                        ""SELECT COUNT_BIG(*) FROM dbo.DimEmployee WHERE IsCurrent = 1"");
                    problems += Check(sb, oltp, dw, ""Нарахування -> FactPayroll"",
                        ""SELECT COUNT_BIG(*) FROM dbo.PayrollAccruals"",
                        ""SELECT COUNT_BIG(*) FROM dbo.FactPayroll"");
                    problems += Check(sb, oltp, dw, ""Відпустки (без скасованих) -> FactVacation"",
                        ""SELECT COUNT_BIG(*) FROM dbo.Vacations WHERE Status <> N'Скасовано'"",
                        ""SELECT COUNT_BIG(*) FROM dbo.FactVacation"");
                    problems += Check(sb, oltp, dw, ""Історія посад + звільнення -> FactEmployeeMovement"",
                        ""SELECT (SELECT COUNT_BIG(*) FROM dbo.PositionHistory) + (SELECT COUNT_BIG(*) FROM dbo.Employees WHERE TerminationDate IS NOT NULL)"",
                        ""SELECT COUNT_BIG(*) FROM dbo.FactEmployeeMovement"");
                    problems += Check(sb, oltp, dw, ""Фонд оплати праці, грн -> FactPayroll"",
                        ""SELECT CAST(SUM(GrossAmount) AS BIGINT) FROM dbo.PayrollAccruals"",
                        ""SELECT CAST(SUM(GrossAmount) AS BIGINT) FROM dbo.FactPayroll"");

                    sb.AppendLine();
                    sb.AppendLine(""3. Якість даних (etl.ErrorRows)"");
                    using (var cmd = new OleDbCommand(
                        ""SELECT ErrorType, ErrorMessage, COUNT(*) FROM etl.ErrorRows "" +
                        ""WHERE LogID IN (SELECT LogID FROM etl.vw_LastRun) GROUP BY ErrorType, ErrorMessage ORDER BY 1, 2"", dw))
                    using (var rd = cmd.ExecuteReader())
                        while (rd.Read())
                            sb.AppendLine(string.Format(""   {0,-14}{1,-45}{2,10:N0}"", rd[0], rd[1], rd[2]));

                    sb.AppendLine();
                    sb.AppendLine(problems == 0 ? ""ПІДСУМОК: розбіжностей немає, дані завантажено повністю.""
                                                : ""ПІДСУМОК: виявлено розбіжностей — "" + problems + "". Перевірте etl.ErrorRows."");
                    if (problems > 0)
                        Dts.Events.FireWarning(0, ""Звіт ETL"", ""Розбіжностей при звірці: "" + problems, """", 0);

                    // Звіт зберігається і в сховищі — його можна переглянути в SSMS
                    using (var ins = new OleDbCommand(""INSERT INTO etl.EtlReport (Problems, ReportFile, ReportText) VALUES (?, ?, ?)"", dw))
                    {
                        ins.Parameters.AddWithValue(""p1"", problems);
                        ins.Parameters.AddWithValue(""p2"", file);
                        ins.Parameters.Add(""p3"", OleDbType.LongVarWChar).Value = sb.ToString();
                        ins.ExecuteNonQuery();
                    }
                }

                File.WriteAllText(file, sb.ToString(), Encoding.UTF8);
                Dts.Events.FireInformation(0, ""Звіт ETL"", ""Звіт збережено: "" + file, """", 0, ref fireAgain);
                Dts.TaskResult = (int)ScriptResults.Success;
            }
            catch (Exception ex)
            {
                Dts.Events.FireError(0, ""Звіт ETL"", ex.Message, """", 0);
                Dts.TaskResult = (int)ScriptResults.Failure;
            }
        }

        // Порівнює значення з джерела і сховища; повертає 1, якщо є розбіжність
        static int Check(StringBuilder sb, OleDbConnection src, OleDbConnection dst, string title, string srcSql, string dstSql)
        {
            long a = Convert.ToInt64(new OleDbCommand(srcSql, src).ExecuteScalar());
            long b = Convert.ToInt64(new OleDbCommand(dstSql, dst).ExecuteScalar());
            sb.AppendLine(string.Format(""   {0,-52}{1,16:N0}{2,16:N0}   {3}"", title, a, b, a == b ? ""OK"" : ""РОЗБІЖНІСТЬ""));
            return a == b ? 0 : 1;
        }

        enum ScriptResults
        {
            Success = Microsoft.SqlServer.Dts.Runtime.DTSExecResult.Success,
            Failure = Microsoft.SqlServer.Dts.Runtime.DTSExecResult.Failure
        };
    }
}
";
    }
}
