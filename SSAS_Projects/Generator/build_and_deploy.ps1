# Компіляція генератора куба, створення і обробка бази SSAS HR_OLAP, збереження проєкту SSAS_Projects\HR_OLAP.
# Потрібно: SQL Server 2022 Analysis Services (багатовимірний режим), бібліотеки AMO у GAC, Visual Studio 2022 (компілятор Roslyn).
# Параметр /noprocess — лише розгорнути структуру без обробки.
param([string]$OutDir = "$env:TEMP\HrOlapGenerator", [switch]$NoProcess)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$csc = "C:\Program Files\Microsoft Visual Studio\2022\Community\MSBuild\Current\Bin\Roslyn\csc.exe"
$g = "C:\Windows\Microsoft.NET\assembly\GAC_MSIL"; $v = "v4.0_15.0.0.0__89845dcd8080cc91"
$refs = @("$g\Microsoft.AnalysisServices\$v\Microsoft.AnalysisServices.DLL",
          "$g\Microsoft.AnalysisServices.Core\$v\Microsoft.AnalysisServices.Core.DLL")
$fw = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319"
New-Item -ItemType Directory -Force $OutDir | Out-Null
$cargs = @("/nologo", "/target:exe", "/platform:anycpu", "/out:$OutDir\HrOlapGenerator.exe", "/lib:$fw",
           "/r:System.dll", "/r:System.Core.dll", "/r:System.Data.dll", "/r:System.Xml.dll", "/r:System.Xml.Linq.dll") +
         ($refs | ForEach-Object { "/r:$_" }) + (Get-ChildItem $here -Filter *.cs | ForEach-Object { $_.FullName })
& $csc $cargs
if ($LASTEXITCODE -ne 0) { throw "Помилка компіляції" }
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$genArgs = @((Join-Path (Split-Path -Parent $here) "HR_OLAP"))
if ($NoProcess) { $genArgs += "/noprocess" }
& "$OutDir\HrOlapGenerator.exe" $genArgs
exit $LASTEXITCODE
