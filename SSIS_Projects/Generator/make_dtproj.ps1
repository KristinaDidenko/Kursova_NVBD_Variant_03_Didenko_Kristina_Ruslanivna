# Створює файли проєкту Integration Services для Visual Studio (SSDT):
# HR_ETL.dtproj, HR_ETL.database, Project.params — за пакетами .dtsx у папці HR_ETL.
param([string]$ProjectDir = (Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) "HR_ETL"))
$ErrorActionPreference = "Stop"
$name = "HR_ETL"
$utf8 = New-Object Text.UTF8Encoding($true)
$packages = Get-ChildItem $ProjectDir -Filter *.dtsx | Sort-Object Name

$pkgList = ""; $pkgMeta = ""
foreach ($p in $packages) {
    [xml]$x = [IO.File]::ReadAllText($p.FullName)
    $r = $x.DocumentElement
    $ns = "www.microsoft.com/SqlServer/Dts"
    $id = $r.GetAttribute("DTSID", $ns); $vg = $r.GetAttribute("VersionGUID", $ns)
    $vb = $r.GetAttribute("VersionBuild", $ns); if (-not $vb) { $vb = "0" }
    $desc = [Security.SecurityElement]::Escape($r.GetAttribute("Description", $ns))
    $entry = if ($p.BaseName -eq "00_Master") { "1" } else { "0" }
    $pkgList += "          <SSIS:Package SSIS:Name=`"$($p.Name)`" SSIS:EntryPoint=`"$entry`" />`r`n"
    $pkgMeta += @"
            <SSIS:PackageMetaData SSIS:Name="$($p.Name)">
              <SSIS:Properties>
                <SSIS:Property SSIS:Name="ID">$id</SSIS:Property>
                <SSIS:Property SSIS:Name="Name">$($p.BaseName)</SSIS:Property>
                <SSIS:Property SSIS:Name="VersionMajor">1</SSIS:Property>
                <SSIS:Property SSIS:Name="VersionMinor">0</SSIS:Property>
                <SSIS:Property SSIS:Name="VersionBuild">$vb</SSIS:Property>
                <SSIS:Property SSIS:Name="VersionComments"></SSIS:Property>
                <SSIS:Property SSIS:Name="VersionGUID">$vg</SSIS:Property>
                <SSIS:Property SSIS:Name="PackageFormatVersion">8</SSIS:Property>
                <SSIS:Property SSIS:Name="Description">$desc</SSIS:Property>
                <SSIS:Property SSIS:Name="ProtectionLevel">0</SSIS:Property>
              </SSIS:Properties>
              <SSIS:Parameters />
            </SSIS:PackageMetaData>

"@
}
$projId = "{" + [guid]::NewGuid().ToString() + "}"
$now = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss.fffffffzzz")
$dtproj = @"
<?xml version="1.0" encoding="utf-8"?>
<Project xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <DeploymentModel>Project</DeploymentModel>
  <ProductVersion>17.0.1016.0</ProductVersion>
  <SchemaVersion>9.0.1.0</SchemaVersion>
  <Database>
    <Name>$name.database</Name>
    <FullPath>$name.database</FullPath>
  </Database>
  <DataSources />
  <DataSourceViews />
  <DeploymentModelSpecificContent>
    <Manifest>
      <SSIS:Project SSIS:ProtectionLevel="DontSaveSensitive" xmlns:SSIS="www.microsoft.com/SqlServer/SSIS">
        <SSIS:Properties>
          <SSIS:Property SSIS:Name="ID">$projId</SSIS:Property>
          <SSIS:Property SSIS:Name="Name">$name</SSIS:Property>
          <SSIS:Property SSIS:Name="VersionMajor">1</SSIS:Property>
          <SSIS:Property SSIS:Name="VersionMinor">0</SSIS:Property>
          <SSIS:Property SSIS:Name="VersionBuild">0</SSIS:Property>
          <SSIS:Property SSIS:Name="VersionComments"></SSIS:Property>
          <SSIS:Property SSIS:Name="CreationDate">$now</SSIS:Property>
          <SSIS:Property SSIS:Name="CreatorName">Kursova NVBD</SSIS:Property>
          <SSIS:Property SSIS:Name="CreatorComputerName">LOCAL</SSIS:Property>
          <SSIS:Property SSIS:Name="Description">ETL облік кадрів: HR_OLTP -&gt; HR_DW</SSIS:Property>
          <SSIS:Property SSIS:Name="FormatVersion">1</SSIS:Property>
        </SSIS:Properties>
        <SSIS:Packages>
$pkgList        </SSIS:Packages>
        <SSIS:ConnectionManagers />
        <SSIS:DeploymentInfo>
          <SSIS:ProjectConnectionParameters />
          <SSIS:PackageInfo>
$pkgMeta          </SSIS:PackageInfo>
        </SSIS:DeploymentInfo>
      </SSIS:Project>
    </Manifest>
  </DeploymentModelSpecificContent>
  <ControlFlowParts />
  <Miscellaneous />
  <Configurations>
    <Configuration>
      <Name>Development</Name>
      <Options>
        <OutputPath>bin</OutputPath>
        <ConnectionMappings />
        <ConnectionProviderMappings />
        <ConnectionSecurityMappings />
        <DatabaseStorageLocations />
        <TargetServerVersion>SQLServer2022</TargetServerVersion>
        <AzureMode>false</AzureMode>
        <ParameterConfigurationValues />
      </Options>
    </Configuration>
  </Configurations>
</Project>
"@
[IO.File]::WriteAllText((Join-Path $ProjectDir "$name.dtproj"), $dtproj, $utf8)

$database = @"
<Database xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns="http://schemas.microsoft.com/analysisservices/2003/engine">
  <ID>$name</ID>
  <Name>$name</Name>
  <CreatedTimestamp>0001-01-01T00:00:00Z</CreatedTimestamp>
  <LastSchemaUpdate>0001-01-01T00:00:00Z</LastSchemaUpdate>
  <LastProcessed>0001-01-01T00:00:00Z</LastProcessed>
  <State>Unprocessed</State>
  <LastUpdate>0001-01-01T00:00:00Z</LastUpdate>
  <DataSourceImpersonationInfo>
    <ImpersonationMode>Default</ImpersonationMode>
    <ImpersonationInfoSecurity>Unchanged</ImpersonationInfoSecurity>
  </DataSourceImpersonationInfo>
</Database>
"@
[IO.File]::WriteAllText((Join-Path $ProjectDir "$name.database"), $database, $utf8)
[IO.File]::WriteAllText((Join-Path $ProjectDir "Project.params"), "<?xml version=`"1.0`"?>`r`n<SSIS:Parameters xmlns:SSIS=`"www.microsoft.com/SqlServer/SSIS`" />", $utf8)
Write-Host "Створено $name.dtproj ($($packages.Count) пакетів)"
