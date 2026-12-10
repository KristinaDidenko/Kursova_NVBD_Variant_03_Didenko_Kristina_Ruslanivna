# Компіляція генератора пакетів і генерація проєкту SSIS_Projects\HR_ETL
# Потрібно: SQL Server 2022 Integration Services (бібліотеки v16 у GAC), Visual Studio 2022 (компілятор Roslyn).
param([string]$OutDir = "$env:TEMP\HrEtlGenerator")
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$csc = "C:\Program Files\Microsoft Visual Studio\2022\Community\MSBuild\Current\Bin\Roslyn\csc.exe"
$g = "C:\Windows\Microsoft.NET\assembly"; $v = "v4.0_16.0.0.0__89845dcd8080cc91"
$refs = @(
  "$g\GAC_MSIL\Microsoft.SqlServer.ManagedDTS\$v\Microsoft.SqlServer.ManagedDTS.dll",
  "$g\GAC_MSIL\Microsoft.SqlServer.DTSPipelineWrap\$v\Microsoft.SqlServer.DTSPipelineWrap.dll",
  "$g\GAC_64\Microsoft.SqlServer.DTSRuntimeWrap\$v\Microsoft.SqlServer.DTSRuntimeWrap.dll",
  "$g\GAC_64\Microsoft.SqlServer.SQLTask\$v\Microsoft.SqlServer.SQLTask.dll",
  "$g\GAC_MSIL\Microsoft.SqlServer.ForEachADOEnumerator\$v\Microsoft.SqlServer.ForEachADOEnumerator.dll",
  "$g\GAC_MSIL\Microsoft.SqlServer.ScriptTask\$v\Microsoft.SqlServer.ScriptTask.dll",
  "$g\GAC_MSIL\Microsoft.SqlServer.VSTAScriptingLib\$v\Microsoft.SqlServer.VSTAScriptingLib.dll")
$fw = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319"
New-Item -ItemType Directory -Force $OutDir | Out-Null
$cargs = @("/nologo", "/target:exe", "/platform:x64", "/out:$OutDir\HrEtlGenerator.exe", "/lib:$fw",
           "/r:System.dll", "/r:System.Core.dll", "/r:System.Data.dll", "/r:System.Xml.dll", "/r:System.Xml.Linq.dll") +
         ($refs | ForEach-Object { "/r:$_" }) + (Get-ChildItem $here -Filter *.cs | ForEach-Object { $_.FullName })
& $csc $cargs
if ($LASTEXITCODE -ne 0) { throw "Помилка компіляції" }
[Console]::OutputEncoding = [Text.Encoding]::UTF8
& "$OutDir\HrEtlGenerator.exe" (Join-Path (Split-Path -Parent $here) "HR_ETL")
$code = $LASTEXITCODE
& (Join-Path $here "make_dtproj.ps1")
exit $code
