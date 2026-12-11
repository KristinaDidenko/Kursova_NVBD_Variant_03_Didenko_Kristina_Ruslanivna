# Генератор проєкту SSRS (Report Server Project): 5 звітів варіанту 7 + дашборд.
# Створює файли .rdl, .rds, .rptproj і .sln. Сервер звітів для цього не потрібен;
# звіти відкриваються у Visual Studio (SSDT) і переглядаються на вкладці Preview.
# Запуск: powershell -File make_reports.ps1 [-Server ".\LOCALHOST"]
param([string]$Server = ".\LOCALHOST", [string]$Out)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
if (-not $Out) { $Out = Join-Path $root 'HR_Reports' }
New-Item -ItemType Directory -Force $Out | Out-Null
$inv = [Globalization.CultureInfo]::InvariantCulture
$script:n = 0
$enc = New-Object Text.UTF8Encoding($true)

function E([string]$s) {
  if ($s.StartsWith("=")) { $s = [regex]::Replace($s, '(?<! )&', ' &'); $s = [regex]::Replace($s, '&(?! )', '& ') }
  [Security.SecurityElement]::Escape($s)
}
function U($x) { ([double]$x).ToString('0.###', $inv) + 'cm' }
function Nm([string]$p = 'tb') { $script:n++; "$p$($script:n)" }
function Save([string]$file, [string]$xml) { [IO.File]::WriteAllText((Join-Path $Out $file), $xml, $enc) }

# ---------------------------------------------------------------- текстове поле
function Box($v, [hashtable]$o = @{}, [switch]$cell) {
  $name = if ($o.Name) { $o.Name } else { Nm }
  $sz = if ($o.Size) { $o.Size } else { 9 }
  $fw = if ($o.Bold) { 'Bold' } elseif ($o.FW) { $o.FW } else { 'Normal' }
  $col = if ($o.Color) { $o.Color } else { '#1F2937' }
  $al = if ($o.Align) { $o.Align } else { 'Left' }
  $fmt = if ($o.Fmt) { '<Format>' + $o.Fmt + '</Format>' } else { '' }
  $it = if ($o.Italic) { '<FontStyle>Italic</FontStyle>' } else { '' }
  $run = '<TextRun><Value>' + (E $v) + '</Value><Style>' + $it + '<FontFamily>Segoe UI</FontFamily><FontSize>' + $sz + 'pt</FontSize><FontWeight>' + (E $fw) + '</FontWeight>' + $fmt + '<Color>' + (E $col) + '</Color></Style></TextRun>'
  $st = ''
  if ($o.Border) { $st += '<Border><Color>#C9D3E0</Color><Style>Solid</Style><Width>0.5pt</Width></Border>' }
  if ($o.Bg) { $st += '<BackgroundColor>' + (E $o.Bg) + '</BackgroundColor>' }
  $st += '<VerticalAlign>Middle</VerticalAlign><PaddingLeft>4pt</PaddingLeft><PaddingRight>4pt</PaddingRight><PaddingTop>2pt</PaddingTop><PaddingBottom>2pt</PaddingBottom>'
  $pos = ''
  if (-not $cell) { $pos = '<Top>' + (U $o.T) + '</Top><Left>' + (U $o.L) + '</Left><Height>' + (U $o.H) + '</Height><Width>' + (U $o.W) + '</Width>' }
  $us = ''; if ($o.Sort) { $us = '<UserSort><SortExpression>' + (E $o.Sort) + '</SortExpression>' + $(if ($o.SortScope) { '<SortExpressionScope>' + $o.SortScope + '</SortExpressionScope>' } else { '' }) + '</UserSort>' }
  $dm = ''; if ($o.DocMap) { $dm = '<DocumentMapLabel>' + (E $o.DocMap) + '</DocumentMapLabel>' }
  $dr = ''; if ($o.Drill) { $dr = '<ActionInfo><Actions><Action><Drillthrough><ReportName>' + $o.Drill.Report + '</ReportName><Parameters><Parameter Name="' + $o.Drill.Param + '"><Value>' + (E $o.Drill.Value) + '</Value></Parameter></Parameters></Drillthrough></Action></Actions></ActionInfo>' }
  '<Textbox Name="' + $name + '"><CanGrow>true</CanGrow>' + $us + '<KeepTogether>true</KeepTogether>' + $dr + $dm + '<Paragraphs><Paragraph><TextRuns>' + $run + '</TextRuns><Style><TextAlign>' + $al + '</TextAlign></Style></Paragraph></Paragraphs><rd:DefaultName>' + $name + '</rd:DefaultName>' + $pos + '<Style>' + $st + '</Style></Textbox>'
}
function Tb($v, $l, $t, $w, $h, [hashtable]$o = @{}) { $o.L = $l; $o.T = $t; $o.W = $w; $o.H = $h; Box $v $o }

function Rect($l, $t, $w, $h, $children, $bg = 'White') {
  '<Rectangle Name="' + (Nm 'rc') + '"><ReportItems>' + $children + '</ReportItems><KeepTogether>true</KeepTogether><Top>' + (U $t) + '</Top><Left>' + (U $l) + '</Left><Height>' + (U $h) + '</Height><Width>' + (U $w) + '</Width><Style><Border><Color>#C9D3E0</Color><Style>Solid</Style><Width>0.75pt</Width></Border><BackgroundColor>' + $bg + '</BackgroundColor></Style></Rectangle>'
}

# ---------------------------------------------------------------- таблиця
function CellsXml($cells, [hashtable]$def) {
  $sb = ''; $skip = 0
  foreach ($c in $cells) {
    if ($skip -gt 0) { $sb += '<TablixCell />'; $skip--; continue }
    $o = @{} + $def
    foreach ($k in $c.Keys) { $o[$k] = $c[$k] }
    $span = if ($c.Span) { [int]$c.Span } else { 1 }
    $sb += '<TablixCell><CellContents>' + (Box $c.E $o -cell) + $(if ($span -gt 1) { '<ColSpan>' + $span + '</ColSpan>' } else { '' }) + '</CellContents></TablixCell>'
    $skip = $span - 1
  }
  $sb
}
function RowXml($cells, $def, $h = 0.65) { '<TablixRow><Height>' + (U $h) + '</Height><TablixCells>' + (CellsXml $cells $def) + '</TablixCells></TablixRow>' }

function Table($name, $ds, $l, $t, $cols, [hashtable]$o = @{}) {
  $hdr = @(); $det = @()
  foreach ($c in $cols) {
    $hh = @{ E = $c.H; A = 'Center' }
    if ($c.S) { $hh.Sort = $c.S }
    $hdr += $hh
    $d = @{ E = $c.E; Fmt = $c.F; Align = $(if ($c.A) { $c.A } else { 'Left' }) }
    if ($c.Drill) { $d.Drill = $c.Drill }
    if ($c.FW) { $d.FW = $c.FW }
    $det += $d
  }
  $hdef = @{ Bold = $true; Color = 'White'; Bg = '#1F4E79'; Border = $true; Size = 9 }
  $ddef = @{ Border = $true; Bg = '=IIf(RowNumber(Nothing) Mod 2 = 0,"#F3F6FA","White")' }
  if ($o.Detail) { foreach ($k in $o.Detail.Keys) { $ddef[$k] = $o.Detail[$k] } }
  $rows = RowXml $hdr $hdef 0.8
  $nrows = 1
  $g = $o.Group
  if ($g) { $rows += RowXml $g.Cells @{ Bold = $true; Border = $true; Bg = '#DCE6F2'; Size = 9 }; $nrows++ }
  $rows += RowXml $det $ddef; $nrows++
  if ($o.Total) { $rows += RowXml $o.Total @{ Bold = $true; Border = $true; Bg = '#BDD0E9'; Size = 9 }; $nrows++ }
  $body = '<TablixBody><TablixColumns>'
  foreach ($c in $cols) { $body += '<TablixColumn><Width>' + (U $c.W) + '</Width></TablixColumn>' }
  $body += '</TablixColumns><TablixRows>' + $rows + '</TablixRows></TablixBody>'
  $colh = '<TablixColumnHierarchy><TablixMembers>' + ('<TablixMember />' * $cols.Count) + '</TablixMembers></TablixColumnHierarchy>'
  $hm = '<TablixMember><KeepWithGroup>After</KeepWithGroup><RepeatOnNewPage>true</RepeatOnNewPage></TablixMember>'
  if ($g) {
    $vis = ''
    if ($g.Toggle) { $vis = '<Visibility><Hidden>true</Hidden><ToggleItem>' + $g.Cells[0].Name + '</ToggleItem></Visibility>' }
    $hm += '<TablixMember><Group Name="' + $g.Name + '"><GroupExpressions><GroupExpression>' + (E $g.Expr) + '</GroupExpression></GroupExpressions></Group><SortExpressions><SortExpression><Value>' + (E $g.Expr) + '</Value></SortExpression></SortExpressions><TablixMembers><TablixMember><KeepWithGroup>After</KeepWithGroup></TablixMember><TablixMember><Group Name="' + $name + '_Details" />' + $vis + '</TablixMember></TablixMembers></TablixMember>'
  } else { $hm += '<TablixMember><Group Name="' + $name + '_Details" /></TablixMember>' }
  if ($o.Total) { $hm += '<TablixMember />' }
  $rowh = '<TablixRowHierarchy><TablixMembers>' + $hm + '</TablixMembers></TablixRowHierarchy>'
  $flt = ''
  if ($o.Filter) { $flt = '<Filters><Filter><FilterExpression>' + (E $o.Filter.Expr) + '</FilterExpression><Operator>' + $o.Filter.Op + '</Operator><FilterValues><FilterValue>' + (E $o.Filter.Value) + '</FilterValue></FilterValues></Filter></Filters>' }
  $w = ($cols | ForEach-Object { $_.W } | Measure-Object -Sum).Sum
  $h = 0.8 + 0.65 * ($nrows - 1)
  '<Tablix Name="' + $name + '">' + $body + $colh + $rowh + '<DataSetName>' + $ds + '</DataSetName>' + $flt + '<Top>' + (U $t) + '</Top><Left>' + (U $l) + '</Left><Height>' + (U $h) + '</Height><Width>' + (U $w) + '</Width><Style><Border><Style>None</Style></Border></Style></Tablix>'
}

# ---------------------------------------------------------------- діаграма
function Axis($name, $title, $fmt, $grid, $loc, $interval = $null, $hide = $false) {
  $x = '<ChartAxis Name="' + $name + '"><Style><FontSize>8pt</FontSize>' + $(if ($fmt) { '<Format>' + $fmt + '</Format>' } else { '' }) + '</Style>'
  if ($title) { $x += '<ChartAxisTitle><Caption>' + (E $title) + '</Caption><Style><FontSize>8pt</FontSize></Style></ChartAxisTitle>' }
  if ($interval) { $x += '<Interval>' + $interval + '</Interval>' }
  $x += '<ChartMajorGridLines><Enabled>' + $(if ($grid) { 'True' } else { 'False' }) + '</Enabled><Style><Border><Color>#E1E6EE</Color></Border></Style></ChartMajorGridLines>'
  if ($loc) { $x += '<Location>' + $loc + '</Location>' }
  if ($hide) { $x += '<Visible>False</Visible>' }
  $x + '</ChartAxis>'
}
function Chart($name, $ds, $l, $t, $w, $h, [hashtable]$o) {
  $cat = $o.Cat; $label = if ($o.CatLabel) { $o.CatLabel } else { $cat }
  $grp = '<Group Name="' + $name + '_cat"><GroupExpressions><GroupExpression>' + (E $cat) + '</GroupExpression></GroupExpressions>'
  if ($o.Filter) { $grp += '<Filters><Filter><FilterExpression>' + (E $o.Filter.Expr) + '</FilterExpression><Operator>' + $o.Filter.Op + '</Operator><FilterValues><FilterValue>' + (E $o.Filter.Value) + '</FilterValue></FilterValues></Filter></Filters>' }
  $grp += '</Group>'
  $sortExpr = if ($o.Sort) { $o.Sort } else { $cat }
  $sortDir = if ($o.SortDesc) { '<Direction>Descending</Direction>' } else { '' }
  $catH = '<ChartCategoryHierarchy><ChartMembers><ChartMember>' + $grp + '<SortExpressions><SortExpression><Value>' + (E $sortExpr) + '</Value>' + $sortDir + '</SortExpression></SortExpressions><Label>' + (E $label) + '</Label></ChartMember></ChartMembers></ChartCategoryHierarchy>'
  $serH = '<ChartSeriesHierarchy><ChartMembers>'
  $ser = '<ChartSeriesCollection>'
  $i = 0; $sec = $false
  foreach ($s in $o.Series) {
    $i++
    $serH += '<ChartMember><Label>' + (E $s.Name) + '</Label></ChartMember>'
    $ty = $s.Type; $sub = if ($s.Sub) { $s.Sub } else { 'Plain' }
    $style = if ($ty -eq 'Line') { '<Style><Border><Color>' + $s.Color + '</Color><Width>2.5pt</Width></Border></Style>' } elseif ($s.Color) { '<Style><BackgroundColor>' + $s.Color + '</BackgroundColor></Style>' } else { '<Style />' }
    $lab = '<ChartDataLabel><Style><FontSize>8pt</FontSize>' + $(if ($s.Fmt) { '<Format>' + $s.Fmt + '</Format>' } else { '' }) + '</Style>' + $(if ($s.Label) { '<Label>' + (E $s.Label) + '</Label>' } else { '' }) + '<Visible>' + $(if ($s.Labels) { 'true' } else { 'false' }) + '</Visible></ChartDataLabel>'
    $mk = if ($ty -eq 'Line') { '<ChartMarker><Type>Circle</Type><Size>6pt</Size><Style><BackgroundColor>' + $s.Color + '</BackgroundColor></Style></ChartMarker>' } else { '' }
    $axisName = if ($s.Axis) { $s.Axis } else { 'Primary' }
    if ($axisName -eq 'Secondary') { $sec = $true }
    $ser += '<ChartSeries Name="s' + $i + '"><ChartDataPoints><ChartDataPoint><ChartDataPointValues><Y>' + (E $s.Y) + '</Y></ChartDataPointValues>' + $lab + $style + $mk + '</ChartDataPoint></ChartDataPoints><Type>' + $ty + '</Type><Subtype>' + $sub + '</Subtype>'
    if (-not $o.Pie) { $ser += '<ValueAxisName>' + $axisName + '</ValueAxisName><CategoryAxisName>Primary</CategoryAxisName>' }
    $ser += '</ChartSeries>'
  }
  $serH += '</ChartMembers></ChartSeriesHierarchy>'; $ser += '</ChartSeriesCollection>'
  if ($o.Pie) { $area = '<ChartAreas><ChartArea Name="Default"><Style /></ChartArea></ChartAreas>' }
  else {
    $cax = '<ChartCategoryAxes>' + (Axis 'Primary' $o.CatTitle $null $false $null $o.CatInterval ([bool]$o.Spark)) + '</ChartCategoryAxes>'
    $vax = '<ChartValueAxes>' + (Axis 'Primary' $o.ValTitle $o.ValFmt (-not $o.Spark) $null $null ([bool]$o.Spark))
    if ($sec) { $vax += (Axis 'Secondary' $o.Val2Title $o.Val2Fmt $false 'Opposite') }
    $vax += '</ChartValueAxes>'
    $area = '<ChartAreas><ChartArea Name="Default">' + $cax + $vax + '<Style /></ChartArea></ChartAreas>'
  }
  $leg = ''
  if ($o.Legend) { $leg = '<ChartLegends><ChartLegend Name="Default"><Style><FontSize>8pt</FontSize></Style><Position>' + $(if ($o.LegendPos) { $o.LegendPos } else { 'BottomCenter' }) + '</Position></ChartLegend></ChartLegends>' }
  $title = if ($o.Spark) { '' } else { '<ChartTitles><ChartTitle Name="Default"><Caption>' + (E $o.Title) + '</Caption><Style><FontSize>10pt</FontSize><FontWeight>Bold</FontWeight><Color>#1F4E79</Color><TextAlign>Left</TextAlign></Style></ChartTitle></ChartTitles>' }
  '<Chart Name="' + $name + '">' + $catH + $serH + '<ChartData>' + $ser + '</ChartData>' + $area + $leg + $title + '<Palette>' + $(if ($o.Palette) { $o.Palette } else { 'BrightPastel' }) + '</Palette><ChartNoDataMessage Name="NoDataMessage"><Caption>Немає даних</Caption><Style><FontSize>10pt</FontSize></Style></ChartNoDataMessage><DataSetName>' + $ds + '</DataSetName><Top>' + (U $t) + '</Top><Left>' + (U $l) + '</Left><Height>' + (U $h) + '</Height><Width>' + (U $w) + '</Width><Style><Border><Color>#C9D3E0</Color><Style>Solid</Style></Border><BackgroundColor>White</BackgroundColor></Style></Chart>'
}

# ---------------------------------------------------------------- набори даних і параметри
$typeMap = @{ s = 'System.String'; i = 'System.Int32'; d = 'System.Decimal'; t = 'System.DateTime'; f = 'System.Double'; b = 'System.Boolean' }
function DataSet([hashtable]$d) {
  $q = '<Query><DataSourceName>' + $d.Src + '</DataSourceName>'
  if ($d.Params) {
    $q += '<QueryParameters>'
    foreach ($k in $d.Params.Keys) { $q += '<QueryParameter Name="' + $k + '"><Value>' + (E $d.Params[$k]) + '</Value></QueryParameter>' }
    $q += '</QueryParameters>'
  }
  if ($d.Proc) { $q += '<CommandType>StoredProcedure</CommandType><CommandText>' + (E $d.Proc) + '</CommandText>' } else { $q += '<CommandText>' + (E $d.Sql) + '</CommandText>' }
  $q += '</Query><Fields>'
  foreach ($f in $d.Fields) { $p = $f -split ':'; $df = if ($p.Count -gt 2) { E $p[2] } else { $p[0] }; $q += '<Field Name="' + $p[0] + '"><DataField>' + $df + '</DataField><rd:TypeName>' + $typeMap[$p[1]] + '</rd:TypeName></Field>' }
  '<DataSet Name="' + $d.Name + '">' + $q + '</Fields></DataSet>'
}
function Param([hashtable]$p) {
  $x = '<ReportParameter Name="' + $p.Name + '"><DataType>' + $p.Type + '</DataType>'
  if ($p.Nullable) { $x += '<Nullable>true</Nullable>' }
  if ($p.Def) { $x += '<DefaultValue><Values>' + (($p.Def | ForEach-Object { '<Value>' + (E "$_") + '</Value>' }) -join '') + '</Values></DefaultValue>' }
  elseif ($p.DefDs) { $x += '<DefaultValue><DataSetReference><DataSetName>' + $p.DefDs[0] + '</DataSetName><ValueField>' + $p.DefDs[1] + '</ValueField></DataSetReference></DefaultValue>' }
  $x += '<Prompt>' + (E $p.Prompt) + '</Prompt>'
  if ($p.Static) { $x += '<ValidValues><ParameterValues>' + (($p.Static | ForEach-Object { '<ParameterValue><Value>' + (E "$($_[0])") + '</Value><Label>' + (E $_[1]) + '</Label></ParameterValue>' }) -join '') + '</ParameterValues></ValidValues>' }
  elseif ($p.ValidDs) { $x += '<ValidValues><DataSetReference><DataSetName>' + $p.ValidDs[0] + '</DataSetName><ValueField>' + $p.ValidDs[1] + '</ValueField><LabelField>' + $p.ValidDs[2] + '</LabelField></DataSetReference></ValidValues>' }
  if ($p.Multi) { $x += '<MultiValue>true</MultiValue>' }
  if ($p.Hidden) { $x += '<Hidden>true</Hidden>' }
  $x + '</ReportParameter>'
}

# ---------------------------------------------------------------- звіт
$dsGuid = @{ HR_OLTP = '3b1c8a52-6f0d-4e3a-9d1b-0a6f4c9e1a01'; HR_DW = '3b1c8a52-6f0d-4e3a-9d1b-0a6f4c9e1a02'; HR_OLAP = '3b1c8a52-6f0d-4e3a-9d1b-0a6f4c9e1a03' }
function Report($file, $datasets, $params, $body, $bodyH, $pageW = 29.7, $pageH = 21.0, $bodyBg = 'White', $footerTxt = '') {
  if ($pageW -lt 15) { $script:small = $true } else { $script:small = $false }
  $m = 1.2; $bw = $pageW - 2 * $m
  $srcs = ($datasets | ForEach-Object { $_.Src } | Select-Object -Unique)
  $x = '<?xml version="1.0" encoding="utf-8"?>' + "`n" + '<Report MustUnderstand="df" xmlns="http://schemas.microsoft.com/sqlserver/reporting/2016/01/reportdefinition" xmlns:rd="http://schemas.microsoft.com/SQLServer/reporting/reportdesigner" xmlns:df="http://schemas.microsoft.com/sqlserver/reporting/2016/01/reportdefinition/defaultfontfamily"><df:DefaultFontFamily>Segoe UI</df:DefaultFontFamily><AutoRefresh>0</AutoRefresh><DataSources>'
  foreach ($s in $srcs) { $x += '<DataSource Name="' + $s + '"><DataSourceReference>' + $s + '</DataSourceReference><rd:SecurityType>None</rd:SecurityType><rd:DataSourceID>' + $dsGuid[$s] + '</rd:DataSourceID></DataSource>' }
  $x += '</DataSources><DataSets>' + (($datasets | ForEach-Object { DataSet $_ }) -join '') + '</DataSets>'
  $foot = '<PageFooter><Height>0.8cm</Height><PrintOnFirstPage>true</PrintOnFirstPage><PrintOnLastPage>true</PrintOnLastPage><ReportItems>' +
    (Tb ('="Облік кадрів — Варіант 7 | ' + $footerTxt + ' | сформовано "&Format(Globals!ExecutionTime,"dd.MM.yyyy HH:mm")') 0 0.15 ($bw - 4) 0.55 @{ Size = 8; Color = '#6B7280' }) +
    (Tb '="Сторінка "&Globals!PageNumber&" з "&Globals!TotalPages' ($bw - 4) 0.15 4 0.55 @{ Size = 8; Color = '#6B7280'; Align = 'Right' }) +
    '</ReportItems><Style><Border><Style>None</Style></Border></Style></PageFooter>'
  $x += '<ReportSections><ReportSection><Body><ReportItems>' + $body + '</ReportItems><Height>' + (U $bodyH) + '</Height><Style><Border><Style>None</Style></Border><BackgroundColor>' + $bodyBg + '</BackgroundColor></Style></Body><Width>' + (U $bw) + '</Width><Page>' + $foot + '<PageHeight>' + (U $pageH) + '</PageHeight><PageWidth>' + (U $pageW) + '</PageWidth><LeftMargin>' + (U $m) + '</LeftMargin><RightMargin>' + (U $m) + '</RightMargin><TopMargin>1cm</TopMargin><BottomMargin>0.8cm</BottomMargin><ColumnSpacing>0.13cm</ColumnSpacing><Style /></Page></ReportSection></ReportSections>'
  if ($params) { $x += '<ReportParameters>' + (($params | ForEach-Object { Param $_ }) -join '') + '</ReportParameters>' }
  $x += '<Language>uk-UA</Language><ConsumeContainerWhitespace>true</ConsumeContainerWhitespace><rd:ReportUnitType>Cm</rd:ReportUnitType><rd:ReportID>' + [guid]::NewGuid().ToString() + '</rd:ReportID></Report>'
  Save $file $x
  Write-Host "  $file"
}
function Title($text, $sub, $w) {
  (Tb $text 0 0 $w 0.95 @{ Size = 16; Bold = $true; Color = '#1F4E79' }) + (Tb $sub 0 0.95 $w 0.6 @{ Size = 9; Color = '#4B5563'; Italic = $true })
}
$yes_no = @(@('true', 'Так'), @('false', 'Ні'))

# ================================================================ Звіт 1. Список працівників відділу
Write-Host 'Звіти:'
$ds = @(
  @{ Name = 'DS_Directorates'; Src = 'HR_OLTP'; Sql = 'SELECT DepartmentID, DepartmentName FROM dbo.Departments WHERE ParentDepartmentID IS NULL ORDER BY DepartmentName'; Fields = 'DepartmentID:i', 'DepartmentName:s' },
  @{ Name = 'DS_Departments'; Src = 'HR_OLTP'; Params = @{ '@Dir' = '=Parameters!Directorate.Value' }
     Sql = "SELECT DepartmentID, CASE WHEN DepartmentID=@Dir THEN N'(уся дирекція) '+DepartmentName ELSE DepartmentName END AS Label FROM dbo.Departments WHERE DepartmentID=@Dir OR ParentDepartmentID=@Dir ORDER BY CASE WHEN DepartmentID=@Dir THEN 0 ELSE 1 END, DepartmentName"; Fields = 'DepartmentID:i', 'Label:s' },
  @{ Name = 'DS_Employees'; Src = 'HR_OLTP'; Proc = 'dbo.usp_Report_DepartmentEmployees'
     Params = [ordered]@{ '@DepartmentID' = '=Parameters!Department.Value'; '@IncludeSubDepartments' = '=Parameters!IncludeSub.Value'; '@OnlyActive' = '=Parameters!OnlyActive.Value' }
     Fields = 'DepartmentName:s', 'PersonnelNumber:s', 'FullName:s', 'PositionName:s', 'Category:s', 'Salary:d', 'HireDate:t', 'TerminationDate:t', 'TenureYears:d' })
$pr = @(
  @{ Name = 'Directorate'; Type = 'Integer'; Prompt = 'Дирекція'; ValidDs = 'DS_Directorates', 'DepartmentID', 'DepartmentName'; DefDs = 'DS_Directorates', 'DepartmentID' },
  @{ Name = 'Department'; Type = 'Integer'; Prompt = 'Відділ'; ValidDs = 'DS_Departments', 'DepartmentID', 'Label'; Def = '=Parameters!Directorate.Value' },
  @{ Name = 'IncludeSub'; Type = 'Boolean'; Prompt = 'Включати підпорядковані відділи'; Static = $yes_no; Def = 'true' },
  @{ Name = 'OnlyActive'; Type = 'Boolean'; Prompt = 'Лише працюючі'; Static = $yes_no; Def = 'true' })
$cols = @(
  @{ H = 'Таб. № ▲▼'; S = '=Fields!PersonnelNumber.Value'; E = '=Fields!PersonnelNumber.Value'; W = 2.7 }, @{ H = 'ПІБ ▲▼'; S = '=Fields!FullName.Value'; E = '=Fields!FullName.Value'; W = 6.3 }, @{ H = 'Посада ▲▼'; S = '=Fields!PositionName.Value'; E = '=Fields!PositionName.Value'; W = 6.2 },
  @{ H = 'Категорія'; E = '=Fields!Category.Value'; W = 3.4 }, @{ H = 'Оклад, грн ▲▼'; S = '=Fields!Salary.Value'; E = '=Fields!Salary.Value'; W = 2.9; F = 'N2'; A = 'Right' },
  @{ H = 'Прийнято ▲▼'; S = '=Fields!HireDate.Value'; E = '=Fields!HireDate.Value'; W = 2.4; F = 'dd.MM.yyyy'; A = 'Center' }, @{ H = 'Стаж, р. ▲▼'; S = '=Fields!TenureYears.Value'; E = '=Fields!TenureYears.Value'; W = 1.9; F = 'N1'; A = 'Right' })
$g = @{ Name = 'DeptGroup'; Expr = '=Fields!DepartmentName.Value'; Cells = @(
    @{ Name = 'tbDeptHdr'; DocMap = '=Fields!DepartmentName.Value'; E = '="▼ "&Fields!DepartmentName.Value&"  —  працівників: "&CountRows()&",  середній оклад: "&Format(Avg(Fields!Salary.Value),"N2")&" грн"'; Span = 7 }, @{}, @{}, @{}, @{}, @{}, @{}) }
$tot = @(@{ E = '="УСЬОГО працівників: "&CountRows()'; Span = 4 }, @{}, @{}, @{}, @{ E = '=Avg(Fields!Salary.Value)'; Fmt = 'N2'; Align = 'Right' }, @{ E = '' }, @{ E = '=Avg(Fields!TenureYears.Value)'; Fmt = 'N1'; Align = 'Right' })
$body = (Title 'Список працівників відділу' '="Відділ: "&Parameters!Department.Label&"  |  з підлеглими: "&Parameters!IncludeSub.Label&"  |  лише працюючі: "&Parameters!OnlyActive.Label' 25.8) +
  (Table 'tblEmployees' 'DS_Employees' 0 1.8 $cols @{ Group = $g; Total = $tot })
Report '01_DepartmentEmployees.rdl' $ds $pr $body 14 29.7 21 'White' 'Список працівників відділу'

# ================================================================ Звіт 2. Використання відпусток
$ds = @(
  @{ Name = 'DS_DeptList'; Src = 'HR_OLTP'; Sql = "SELECT 0 AS DepartmentID, N'(усі відділи)' AS DepartmentName, 0 AS Ord UNION ALL SELECT DepartmentID, DepartmentName, 1 FROM dbo.Departments WHERE ParentDepartmentID IS NOT NULL ORDER BY Ord, DepartmentName"; Fields = 'DepartmentID:i', 'DepartmentName:s' },
  @{ Name = 'DS_Vacations'; Src = 'HR_OLTP'; Proc = 'dbo.usp_Report_VacationUsage'
     Params = [ordered]@{ '@DateFrom' = '=Parameters!DateFrom.Value'; '@DateTo' = '=Parameters!DateTo.Value'; '@DepartmentID' = '=IIf(Parameters!Department.Value=0,Nothing,Parameters!Department.Value)' }
     Fields = 'DepartmentName:s', 'VacationType:s', 'VacationsCount:i', 'EmployeesCount:i', 'TotalDays:i', 'AvgDays:d' })
$pr = @(
  @{ Name = 'DateFrom'; Type = 'DateTime'; Prompt = 'Період з'; Def = '=DateSerial(2024,1,1)' },
  @{ Name = 'DateTo'; Type = 'DateTime'; Prompt = 'Період по'; Def = '=DateSerial(2024,12,31)' },
  @{ Name = 'Department'; Type = 'Integer'; Prompt = 'Відділ'; ValidDs = 'DS_DeptList', 'DepartmentID', 'DepartmentName'; Def = '0' })
$isTot = '=Fields!VacationType.Value = "Разом по відділу" OrElse IsNothing(Fields!VacationType.Value)'
$cols = @(
  @{ H = 'Відділ ▲▼'; S = '=Fields!DepartmentName.Value'; E = '=Fields!DepartmentName.Value'; W = 7.4 }, @{ H = 'Тип відпустки'; E = '=IIf(IsNothing(Fields!VacationType.Value),"УСЬОГО",Fields!VacationType.Value)'; W = 6.6 },
  @{ H = 'Відпусток ▲▼'; S = '=Fields!VacationsCount.Value'; E = '=Fields!VacationsCount.Value'; W = 3.0; F = 'N0'; A = 'Right' }, @{ H = 'Працівників'; E = '=Fields!EmployeesCount.Value'; W = 3.0; F = 'N0'; A = 'Right' },
  @{ H = 'Днів усього ▲▼'; S = '=Fields!TotalDays.Value'; E = '=Fields!TotalDays.Value'; W = 3.0; F = 'N0'; A = 'Right' }, @{ H = 'Середня, днів'; E = '=Fields!AvgDays.Value'; W = 3.0; F = 'N1'; A = 'Right' })
$det = @{ FW = '=IIf(' + $isTot.Substring(1) + ',"Bold","Normal")'; Bg = '=IIf(' + $isTot.Substring(1) + ',"#DCE6F2",IIf(RowNumber(Nothing) Mod 2 = 0,"#F3F6FA","White"))' }
foreach ($c in $cols) { $c.FW = $det.FW }
$chart = Chart 'chVacDays' 'DS_Vacations' 0 1.7 25.8 6.8 @{ Title = 'Днів відпусток за типами'; CatInterval = 1; Cat = '=Fields!VacationType.Value'
    Filter = @{ Expr = '=IIf(IsNothing(Fields!VacationType.Value),"Разом по відділу",Fields!VacationType.Value)'; Op = 'NotEqual'; Value = 'Разом по відділу' }
    Series = @(@{ Name = 'Днів'; Y = '=Sum(Fields!TotalDays.Value)'; Type = 'Column'; Color = '#2F75B5'; Labels = $true; Fmt = 'N0' }); ValFmt = 'N0'; ValTitle = 'Днів' }
$body = (Title 'Використання відпусток' '="Період: "&Format(Parameters!DateFrom.Value,"dd.MM.yyyy")&" — "&Format(Parameters!DateTo.Value,"dd.MM.yyyy")&"  |  "&Parameters!Department.Label&"  |  підсумки ROLLUP за відділами та загальний"' 25.8) + $chart +
  (Table 'tblVacations' 'DS_Vacations' 0 8.8 $cols @{ Detail = @{ Bg = $det.Bg } })
Report '02_VacationUsage.rdl' $ds $pr $body 40 29.7 21 'White' 'Використання відпусток'

# ================================================================ Звіт 3. Довідка працівника
$ds = @(
  @{ Name = 'DS_Lookup'; Src = 'HR_OLTP'; Params = @{ '@pn' = '=Parameters!PersonnelNumber.Value' }; Sql = 'SELECT EmployeeID FROM dbo.Employees WHERE PersonnelNumber=@pn'; Fields = , 'EmployeeID:i' },
  @{ Name = 'DS_Cert'; Src = 'HR_OLTP'; Proc = 'dbo.usp_Report_EmployeeCertificate'; Params = @{ '@EmployeeID' = '=Parameters!EmployeeID.Value' }
     Fields = 'PersonnelNumber:s', 'FullName:s', 'BirthDate:t', 'HireDate:t', 'TerminationDate:t', 'CurrentDepartment:s', 'CurrentPosition:s', 'CurrentSalary:d', 'TenureYears:d', 'StartDate:t', 'EndDate:t', 'HistDepartment:s', 'HistPosition:s', 'HistSalary:d', 'ChangeReason:s' })
$pr = @(@{ Name = 'PersonnelNumber'; Type = 'String'; Prompt = 'Табельний номер'; Def = 'TN00000170' }, @{ Name = 'EmployeeID'; Type = 'Integer'; Prompt = 'EmployeeID'; DefDs = 'DS_Lookup', 'EmployeeID'; Hidden = $true })
function F1($f) { '=First(Fields!' + $f + '.Value,"DS_Cert")' }
$lbl = @{ Bold = $true; Color = '#1F4E79'; Size = 10 }; $val = @{ Size = 10 }
$info = ''
$rows = @(@('Табельний номер', (F1 'PersonnelNumber'), $null), @('Прізвище, ім''я, по батькові', (F1 'FullName'), $null), @('Дата народження', (F1 'BirthDate'), 'dd.MM.yyyy'),
  @('Дата прийняття на роботу', (F1 'HireDate'), 'dd.MM.yyyy'), @('Дата звільнення', ('=IIf(IsNothing(First(Fields!TerminationDate.Value,"DS_Cert")),"працює",Format(First(Fields!TerminationDate.Value,"DS_Cert"),"dd.MM.yyyy"))'), $null),
  @('Поточний відділ', (F1 'CurrentDepartment'), $null), @('Поточна посада', (F1 'CurrentPosition'), $null), @('Поточний оклад, грн', (F1 'CurrentSalary'), 'N2'), @('Загальний стаж, років', (F1 'TenureYears'), 'N1'))
$y = 0.2
foreach ($r in $rows) { $o = @{} + $val; if ($r[2]) { $o.Fmt = $r[2] }; $info += (Tb $r[0] 0.3 $y 9.2 0.65 $lbl) + (Tb $r[1] 9.6 $y 12 0.65 $o); $y += 0.7 }
$card = Rect 0 1.8 25.8 ($y + 0.3) $info '#F7FAFD'
$cols = @(
  @{ H = 'З'; E = '=Fields!StartDate.Value'; W = 2.6; F = 'dd.MM.yyyy'; A = 'Center' }, @{ H = 'По'; E = '=IIf(IsNothing(Fields!EndDate.Value),"по тепер. час",Format(Fields!EndDate.Value,"dd.MM.yyyy"))'; W = 3.0; A = 'Center' },
  @{ H = 'Відділ'; E = '=Fields!HistDepartment.Value'; W = 6.6 }, @{ H = 'Посада'; E = '=Fields!HistPosition.Value'; W = 6.2 }, @{ H = 'Оклад, грн'; E = '=Fields!HistSalary.Value'; W = 3.0; F = 'N2'; A = 'Right' },
  @{ H = 'Підстава зміни'; E = '=Fields!ChangeReason.Value'; W = 4.4 })
$top2 = 1.8 + $y + 0.3 + 0.4
$body = (Title 'Довідка про трудову діяльність працівника' '="Табельний номер: "&Parameters!PersonnelNumber.Value&"  |  довідка видана "&Format(Today(),"dd.MM.yyyy")' 25.8) + $card +
  (Tb 'Історія переміщень, посад і окладів' 0 ($top2 - 0.05) 20 0.7 @{ Size = 11; Bold = $true; Color = '#1F4E79' }) + (Table 'tblHistory' 'DS_Cert' 0 ($top2 + 0.7) $cols @{}) +
  (Tb 'Керівник відділу кадрів ____________________      М.П.' 0 ($top2 + 9) 20 0.7 @{ Size = 10 })
Report '03_EmployeeCertificate.rdl' $ds $pr $body ($top2 + 10) 29.7 21 'White' 'Довідка працівника'

# ================================================================ Звіт 4. Відділи з керівниками
$ds = @(
  @{ Name = 'DS_Cities'; Src = 'HR_OLTP'; Sql = 'SELECT DISTINCT City FROM dbo.Departments WHERE City IS NOT NULL ORDER BY City'; Fields = , 'City:s' },
  @{ Name = 'DS_DeptMgr'; Src = 'HR_OLTP'; Proc = 'dbo.usp_Report_DepartmentsWithManagers'
     Fields = 'DepartmentCode:s', 'DepartmentName:s', 'ParentDepartment:s', 'City:s', 'ManagerName:s', 'ManagerPosition:s', 'ManagerPhone:s', 'Headcount:i' })
$pr = @(@{ Name = 'City'; Type = 'String'; Prompt = 'Місто (одне або декілька)'; ValidDs = 'DS_Cities', 'City', 'City'; DefDs = 'DS_Cities', 'City'; Multi = $true })
$grpExpr = '=IIf(IsNothing(Fields!ParentDepartment.Value),Fields!DepartmentName.Value,Fields!ParentDepartment.Value)'
$cols = @(
  @{ H = 'Код'; E = '=Fields!DepartmentCode.Value'; W = 2.4 }, @{ H = 'Відділ'; E = '=Fields!DepartmentName.Value'; W = 6.6 }, @{ H = 'Місто'; E = '=Fields!City.Value'; W = 2.6 },
  @{ H = 'Керівник'; E = '=Fields!ManagerName.Value'; W = 5.0 }, @{ H = 'Посада керівника'; E = '=Fields!ManagerPosition.Value'; W = 4.0 }, @{ H = 'Телефон'; E = '=Fields!ManagerPhone.Value'; W = 3.0 },
  @{ H = 'Штат'; E = '=Fields!Headcount.Value'; W = 2.0; F = 'N0'; A = 'Right' })
$g = @{ Name = 'DirGroup'; Expr = $grpExpr; Toggle = $true; Cells = @(
    @{ Name = 'tbDirHdr'; E = ('=' + $grpExpr.Substring(1) + '&"  (підрозділів: "&CountRows()&")"'); Span = 6 }, @{}, @{}, @{}, @{}, @{}, @{ E = '=Sum(Fields!Headcount.Value)'; Fmt = 'N0'; Align = 'Right' }) }
$tot = @(@{ E = '="УСЬОГО підрозділів: "&CountRows()'; Span = 6 }, @{}, @{}, @{}, @{}, @{}, @{ E = '=Sum(Fields!Headcount.Value)'; Fmt = 'N0'; Align = 'Right' })
$body = (Title 'Список відділів з керівниками' '="Міста: "&Join(Parameters!City.Label,", ")&"  |  натисніть [+] щоб розгорнути дирекцію (drill-down)"' 25.8) +
  (Table 'tblDepts' 'DS_DeptMgr' 0 1.8 $cols @{ Group = $g; Total = $tot; Filter = @{ Expr = '=Fields!City.Value'; Op = 'In'; Value = '=Parameters!City.Value' } })
Report '04_DepartmentsWithManagers.rdl' $ds $pr $body 20 29.7 21 'White' 'Відділи з керівниками'

# ================================================================ Звіт 5. Плинність кадрів
$ds = @(
  @{ Name = 'DS_Turnover'; Src = 'HR_OLTP'; Proc = 'dbo.usp_Report_Turnover'; Params = [ordered]@{ '@YearFrom' = '=Parameters!YearFrom.Value'; '@YearTo' = '=Parameters!YearTo.Value' }
     Fields = 'Year:i', 'DepartmentName:s', 'HeadcountStart:i', 'HeadcountEnd:i', 'Hired:i', 'Terminated:i', 'TerminatedVoluntary:i', 'TurnoverRatePct:d' })
$years = 2006..2025 | ForEach-Object { , @($_, "$_") }
$pr = @(@{ Name = 'YearFrom'; Type = 'Integer'; Prompt = 'Рік з'; Static = $years; Def = '2021' }, @{ Name = 'YearTo'; Type = 'Integer'; Prompt = 'Рік по'; Static = $years; Def = '2025' })
$chart = Chart 'chTurnover' 'DS_Turnover' 0 1.7 25.8 7.6 @{ Title = 'Прийом, звільнення та плинність кадрів за роками'; CatInterval = 1; Cat = '=Fields!Year.Value'; Legend = $true
  Series = @(@{ Name = 'Прийнято'; Y = '=Sum(Fields!Hired.Value)'; Type = 'Column'; Color = '#4C9F70'; Labels = $true; Fmt = 'N0' }, @{ Name = 'Звільнено'; Y = '=Sum(Fields!Terminated.Value)'; Type = 'Column'; Color = '#D9534F'; Labels = $true; Fmt = 'N0' },
    @{ Name = 'Плинність, % (середня по відділах)'; Y = '=Avg(Fields!TurnoverRatePct.Value)'; Type = 'Line'; Color = '#F0A30A'; Axis = 'Secondary'; Labels = $true; Fmt = 'N1' }); ValTitle = 'Осіб'; Val2Title = '%'; ValFmt = 'N0'; Val2Fmt = 'N0' }
$bg = '=IIf(Fields!TurnoverRatePct.Value>=25,"#F4B6B3",IIf(Fields!TurnoverRatePct.Value>=15,"#FBE3A6","White"))'
$cell = Box '=Sum(Fields!TurnoverRatePct.Value)' @{ Fmt = 'N1'; Align = 'Right'; Border = $true; Bg = $bg; Size = 8 } -cell
$yh = Box '=Fields!Year.Value' @{ Bold = $true; Color = 'White'; Bg = '#1F4E79'; Align = 'Center'; Border = $true; Size = 9 } -cell
$dh = Box '=Fields!DepartmentName.Value' @{ Border = $true; Size = 8 } -cell
$corner = Box 'Відділ \ Рік (плинність, %)' @{ Bold = $true; Color = 'White'; Bg = '#1F4E79'; Border = $true; Size = 9 } -cell
$matrix = '<Tablix Name="mxTurnover"><TablixCorner><TablixCornerRows><TablixCornerRow><TablixCornerCell><CellContents>' + $corner + '</CellContents></TablixCornerCell></TablixCornerRow></TablixCornerRows></TablixCorner>' +
  '<TablixBody><TablixColumns><TablixColumn><Width>2cm</Width></TablixColumn></TablixColumns><TablixRows><TablixRow><Height>0.55cm</Height><TablixCells><TablixCell><CellContents>' + $cell + '</CellContents></TablixCell></TablixCells></TablixRow></TablixRows></TablixBody>' +
  '<TablixColumnHierarchy><TablixMembers><TablixMember><Group Name="grpYear"><GroupExpressions><GroupExpression>=Fields!Year.Value</GroupExpression></GroupExpressions></Group><SortExpressions><SortExpression><Value>=Fields!Year.Value</Value></SortExpression></SortExpressions><TablixHeader><Size>0.7cm</Size><CellContents>' + $yh + '</CellContents></TablixHeader></TablixMember></TablixMembers></TablixColumnHierarchy>' +
  '<TablixRowHierarchy><TablixMembers><TablixMember><Group Name="grpDept"><GroupExpressions><GroupExpression>=Fields!DepartmentName.Value</GroupExpression></GroupExpressions></Group><SortExpressions><SortExpression><Value>=Fields!DepartmentName.Value</Value></SortExpression></SortExpressions><TablixHeader><Size>8cm</Size><CellContents>' + $dh + '</CellContents></TablixHeader></TablixMember></TablixMembers></TablixRowHierarchy>' +
  '<DataSetName>DS_Turnover</DataSetName><Top>' + (U 9.8) + '</Top><Left>0cm</Left><Height>1.25cm</Height><Width>10cm</Width><Style><Border><Style>None</Style></Border></Style></Tablix>'
$body = (Title 'Аналіз плинності кадрів' '="Період: "&Parameters!YearFrom.Value&" — "&Parameters!YearTo.Value&"  |  червоний фон — плинність ≥ 25%, жовтий — ≥ 15%"' 25.8) + $chart + $matrix
Report '05_Turnover.rdl' $ds $pr $body 23 29.7 21 'White' 'Плинність кадрів'

# ================================================================ Звіт 6. Дашборд (HR_DW)
$jY = 'JOIN dbo.DimDate d ON d.DateKey=a.DateKey'
$ds = @(
  @{ Name = 'DS_Years'; Src = 'HR_DW'; Sql = 'SELECT DISTINCT Year FROM dbo.DimDate WHERE Year BETWEEN 2007 AND 2025 ORDER BY Year DESC'; Fields = , 'Year:i' },
  @{ Name = 'DS_KPI'; Src = 'HR_DW'; Params = @{ '@Year' = '=Parameters!Year.Value' }; Fields = 'Payroll:d', 'PayrollPrev:d', 'AvgAccrual:d', 'Hired:i', 'Terminated:i', 'Headcount:i', 'Vacations:i', 'TurnoverPct:d'
     Sql = @"
SELECT
 p.Payroll, p.PayrollPrev, p.AvgAccrual, m.Hired, m.Terminated, m.Headcount, v.Vacations,
 CAST(m.Terminated * 100.0 / NULLIF(m.Headcount, 0) AS decimal(9,2)) AS TurnoverPct
FROM
 (SELECT SUM(CASE WHEN d.Year=@Year THEN a.GrossAmount END) AS Payroll,
         SUM(CASE WHEN d.Year=@Year-1 THEN a.GrossAmount END) AS PayrollPrev,
         SUM(CASE WHEN d.Year=@Year THEN a.GrossAmount END) / NULLIF(SUM(CASE WHEN d.Year=@Year THEN a.AccrualCount END),0) AS AvgAccrual
  FROM dbo.AggPayrollDepartmentMonth a JOIN dbo.DimDate d ON d.DateKey=a.DateKey WHERE d.Year IN (@Year,@Year-1)) p,
 (SELECT SUM(CASE WHEN d.Year=@Year AND f.MovementType=N'Прийом' THEN 1 ELSE 0 END) AS Hired,
         SUM(CASE WHEN d.Year=@Year AND f.MovementType=N'Звільнення' THEN 1 ELSE 0 END) AS Terminated,
         SUM(f.HeadcountChange) AS Headcount
  FROM dbo.FactEmployeeMovement f JOIN dbo.DimDate d ON d.DateKey=f.DateKey WHERE d.Year<=@Year) m,
 (SELECT COUNT(*) AS Vacations FROM dbo.FactVacation fv JOIN dbo.DimDate d ON d.DateKey=fv.StartDateKey WHERE d.Year=@Year) v
"@ },
  @{ Name = 'DS_ByYear'; Src = 'HR_DW'; Sql = "SELECT d.Year, SUM(a.GrossAmount) AS Payroll FROM dbo.AggPayrollDepartmentMonth a $jY GROUP BY d.Year ORDER BY d.Year"; Fields = 'Year:i', 'Payroll:d' },
  @{ Name = 'DS_ByMonth'; Src = 'HR_DW'; Params = @{ '@Year' = '=Parameters!Year.Value' }; Fields = 'M:i', 'Cur:d', 'Prev:d'
     Sql = "SELECT d.Month AS M, SUM(CASE WHEN d.Year=@Year THEN a.GrossAmount END) AS Cur, SUM(CASE WHEN d.Year=@Year-1 THEN a.GrossAmount END) AS Prev FROM dbo.AggPayrollDepartmentMonth a $jY WHERE d.Year IN (@Year,@Year-1) GROUP BY d.Month ORDER BY d.Month" },
  @{ Name = 'DS_ByDirectorate'; Src = 'HR_DW'; Params = @{ '@Year' = '=Parameters!Year.Value' }; Fields = 'DirectorateName:s', 'Payroll:d'
     Sql = "SELECT dd.DirectorateName, SUM(a.GrossAmount) AS Payroll FROM dbo.AggPayrollDepartmentMonth a $jY JOIN dbo.DimDepartment dd ON dd.DepartmentKey=a.DepartmentKey WHERE d.Year=@Year GROUP BY dd.DirectorateName ORDER BY Payroll DESC" },
  @{ Name = 'DS_TopDepts'; Src = 'HR_DW'; Params = @{ '@Year' = '=Parameters!Year.Value' }; Fields = 'DepartmentName:s', 'Payroll:d'
     Sql = "SELECT TOP 10 dd.DepartmentName, SUM(a.GrossAmount) AS Payroll FROM dbo.AggPayrollDepartmentMonth a $jY JOIN dbo.DimDepartment dd ON dd.DepartmentKey=a.DepartmentKey WHERE d.Year=@Year GROUP BY dd.DepartmentName ORDER BY Payroll DESC" })
$pr = @(@{ Name = 'Year'; Type = 'Integer'; Prompt = 'Рік'; ValidDs = 'DS_Years', 'Year', 'Year'; Def = '2025' })
function K($ds, $f) { '=First(Fields!' + $f + '.Value,"' + $ds + '")' }
function Card($l, $t, $w, $h, $label, $valExpr, $fmt, $subExpr, $subColor = '#6B7280') {
  $vs = 18
  $c = (Tb $label 0.2 0.15 ($w - 0.4) 0.55 @{ Size = 8; Color = '#6B7280'; Bold = $true }) + (Tb $valExpr 0.2 0.7 ($w - 0.4) 1.0 @{ Size = $vs; Bold = $true; Color = '#1F4E79'; Fmt = $fmt }) + (Tb $subExpr 0.2 1.7 ($w - 0.4) 0.55 @{ Size = 8; Color = $subColor })
  Rect $l $t $w $h $c
}
$cw = 5.0; $gap = 0.4; $kt = 1.8; $kh = 2.5
$pc = '=First(Fields!Payroll.Value,"DS_KPI")'; $pp = '=First(Fields!PayrollPrev.Value,"DS_KPI")'
$cards = (Card 0 $kt $cw $kh 'ФОП, МЛН ГРН' ('=' + (K 'DS_KPI' 'Payroll').Substring(1) + '/1000000') 'N1' ('=IIf(IsNothing(' + $pp.Substring(1) + ') OrElse ' + $pp.Substring(1) + '=0,"—",IIf(' + $pc.Substring(1) + '>=' + $pp.Substring(1) + ',"▲ ","▼ ")&Format(' + $pc.Substring(1) + '/' + $pp.Substring(1) + '-1,"+0.0%;-0.0%")&" до "&(Parameters!Year.Value-1))')) +
  (Card ($cw + $gap) $kt $cw $kh 'СЕР. НАРАХУВАННЯ, ГРН' (K 'DS_KPI' 'AvgAccrual') 'N0' '="на одного працівника за місяць"') +
  (Card (2 * ($cw + $gap)) $kt $cw $kh 'ПРИЙНЯТО / ЗВІЛЬНЕНО' ('=Format(' + (K 'DS_KPI' 'Hired').Substring(1) + ',"N0")&" / "&Format(' + (K 'DS_KPI' 'Terminated').Substring(1) + ',"N0")') $null ('="чистий приріст: "&Format(' + (K 'DS_KPI' 'Hired').Substring(1) + '-' + (K 'DS_KPI' 'Terminated').Substring(1) + ',"+0;-0")')) +
  (Card (3 * ($cw + $gap)) $kt $cw $kh 'ЧИСЕЛЬНІСТЬ НА КІНЕЦЬ РОКУ' (K 'DS_KPI' 'Headcount') 'N0' '="осіб"') +
  (Card (4 * ($cw + $gap)) $kt ($cw + 0.1) $kh 'ВІДПУСТОК РОЗПОЧАТО' (K 'DS_KPI' 'Vacations') 'N0' '="за рік"')
$ct = $kt + $kh + 0.4; $chh = 6.6; $cw3 = 8.5
$charts = (Chart 'chYear' 'DS_ByYear' 0 $ct $cw3 $chh @{ Title = 'Динаміка ФОП за роками, млн грн'; Cat = '=Fields!Year.Value'; Series = @(@{ Name = 'ФОП'; Y = '=Sum(Fields!Payroll.Value)/1000000'; Type = 'Line'; Color = '#1F4E79'; Fmt = 'N0' }); ValFmt = 'N0' }) +
  (Chart 'chMonth' 'DS_ByMonth' ($cw3 + 0.4) $ct $cw3 $chh @{ Title = '="ФОП по місяцях: "&Parameters!Year.Value&" проти "&(Parameters!Year.Value-1)&", млн грн"'; CatInterval = 1; Cat = '=Fields!M.Value'; CatLabel = '=MonthName(Fields!M.Value,True)'; Legend = $true
      Series = @(@{ Name = 'Поточний рік'; Y = '=Sum(Fields!Cur.Value)/1000000'; Type = 'Column'; Color = '#2F75B5' }, @{ Name = 'Попередній рік'; Y = '=Sum(Fields!Prev.Value)/1000000'; Type = 'Column'; Color = '#A6B8CF' }); ValFmt = 'N1' }) +
  (Chart 'chDir' 'DS_ByDirectorate' (2 * ($cw3 + 0.4)) $ct ($cw3 + 0.1) $chh @{ Title = 'Структура ФОП за дирекціями'; Cat = '=Fields!DirectorateName.Value'; Pie = $true; Legend = $true; LegendPos = 'RightCenter'; Sort = '=Sum(Fields!Payroll.Value)'; SortDesc = $true
      Series = @(@{ Name = 'ФОП'; Y = '=Sum(Fields!Payroll.Value)'; Type = 'Shape'; Sub = 'Pie'; Labels = $true; Label = '#PERCENT{P0}' }) })
$bt = $ct + $chh + 0.4
$bar = Chart 'chTop' 'DS_TopDepts' 0 $bt 17.4 6.4 @{ Title = 'Топ-10 відділів за ФОП, млн грн'; CatInterval = 1; Cat = '=Fields!DepartmentName.Value'; Sort = '=Sum(Fields!Payroll.Value)'; SortDesc = $false
  Series = @(@{ Name = 'ФОП'; Y = '=Sum(Fields!Payroll.Value)/1000000'; Type = 'Bar'; Color = '#2F75B5'; Labels = $true; Fmt = 'N1' }); ValFmt = 'N0' }
$tp = K 'DS_KPI' 'TurnoverPct'
$gauge = '<GaugePanel Name="gpTurn"><RadialGauges><RadialGauge Name="rgTurn"><Top>3</Top><Left>5</Left><Height>94</Height><Width>90</Width><GaugeScales><RadialScale Name="rsTurn"><GaugePointers><RadialPointer Name="rpTurn"><GaugeInputValue><Value>' + (E $tp) + '</Value></GaugeInputValue><Style><BackgroundColor>#1F4E79</BackgroundColor></Style></RadialPointer></GaugePointers>' +
  '<ScaleRanges><ScaleRange Name="rngOk"><StartValue><Value>0</Value></StartValue><EndValue><Value>5</Value></EndValue><Style><BackgroundColor>#4C9F70</BackgroundColor></Style></ScaleRange><ScaleRange Name="rngWarn"><StartValue><Value>5</Value></StartValue><EndValue><Value>10</Value></EndValue><Style><BackgroundColor>#F0A30A</BackgroundColor></Style></ScaleRange><ScaleRange Name="rngBad"><StartValue><Value>10</Value></StartValue><EndValue><Value>20</Value></EndValue><Style><BackgroundColor>#D9534F</BackgroundColor></Style></ScaleRange></ScaleRanges>' +
  '<MinimumValue><Value>0</Value></MinimumValue><MaximumValue><Value>20</Value></MaximumValue></RadialScale></GaugeScales><PivotX>50</PivotX><PivotY>60</PivotY></RadialGauge></RadialGauges><DataSetName>DS_KPI</DataSetName><Top>1.0cm</Top><Left>0.2cm</Left><Height>4.7cm</Height><Width>8.0cm</Width><Style><Border><Style>None</Style></Border></Style></GaugePanel>'
$gbox = '<Rectangle Name="rcGauge"><ReportItems>' + (Tb 'Плинність кадрів, % (звільнено / чисельність)' 0.2 0.1 8 0.6 @{ Size = 10; Bold = $true; Color = '#1F4E79' }) + $gauge + (Tb ('="Значення: "&Format(' + $tp.Substring(1) + ',"N2")&" %"') 0.2 5.7 8 0.6 @{ Size = 9; Bold = $true; Align = 'Center' }) + '</ReportItems><KeepTogether>true</KeepTogether><Top>' + (U $bt) + '</Top><Left>' + (U 17.8) + '</Left><Height>' + (U 6.4) + '</Height><Width>' + (U 8.4) + '</Width><Style><Border><Color>#C9D3E0</Color><Style>Solid</Style><Width>0.75pt</Width></Border><BackgroundColor>White</BackgroundColor></Style></Rectangle>'
$spark = Chart 'spYear' 'DS_ByYear' 2.9 ($kt + 0.7) 2.0 1.0 @{ Spark = $true; Cat = '=Fields!Year.Value'; Series = @(@{ Name = 'ФОП'; Y = '=Sum(Fields!Payroll.Value)'; Type = 'Line'; Color = '#1F4E79' }) }
$body = (Tb '="Дашборд кадрової аналітики — "&Parameters!Year.Value&" рік"' 0 0 26 1.0 @{ Size = 18; Bold = $true; Color = '#1F4E79'; DocMap = 'Дашборд кадрової аналітики' }) + (Tb 'Джерело: сховище даних HR_DW (факти нарахувань, відпусток і руху персоналу)' 0 0.95 26 0.55 @{ Size = 9; Italic = $true; Color = '#4B5563' }) + $cards + $spark + $charts + $bar + $gbox
Report '06_HR_Dashboard.rdl' $ds $pr $body ($bt + 6.6) 29.7 21 '#EEF2F7' 'Дашборд'

# ================================================================ Звіт 8. Підзвіт «Підрозділи за містами» (використовується як Subreport у звіті 7)
$ds = @(@{ Name = 'DS_CityStat'; Src = 'HR_OLTP'; Sql = 'SELECT City, COUNT(*) AS Cnt FROM dbo.Departments WHERE City IS NOT NULL GROUP BY City ORDER BY City'; Fields = 'City:s', 'Cnt:i' })
$cols = @(@{ H = 'Місто'; E = '=Fields!City.Value'; W = 4.6 }, @{ H = 'Підрозділів'; E = '=Fields!Cnt.Value'; W = 3.0; F = 'N0'; A = 'Right' })
$tot = @(@{ E = 'Усього' }, @{ E = '=Sum(Fields!Cnt.Value)'; Fmt = 'N0'; Align = 'Right' })
$body = (Tb 'Підрозділи за містами' 0 0 7.6 0.7 @{ Size = 11; Bold = $true; Color = '#1F4E79' }) + (Table 'tblCities' 'DS_CityStat' 0 0.9 $cols @{ Total = $tot })
Report '08_Sub_DepartmentsByCity.rdl' $ds $null $body 7 10 21 'White' 'Підзвіт'

# ================================================================ Звіт 7. Аналітика з куба HR_OLAP (MDX, підзвіт, drill-through)
$mdx = 'SELECT NON EMPTY { [Measures].[Фонд оплати праці], [Measures].[Ковзне середнє ФОП, 3 періоди], [Measures].[Середня зарплата], [Measures].[Кількість працівників] } ON COLUMNS, Filter([Дата].[Календар].[Рік].Members, NOT IsEmpty([Measures].[Фонд оплати праці])) ON ROWS FROM [Кадри]'
$ds = @(@{ Name = 'DS_Cube'; Src = 'HR_OLAP'; Sql = $mdx
    Fields = 'Year:s:[Дата].[Календар].[Рік].[MEMBER_CAPTION]', 'Payroll:d:[Measures].[Фонд оплати праці]', 'MovAvg:d:[Measures].[Ковзне середнє ФОП, 3 періоди]', 'AvgSalary:d:[Measures].[Середня зарплата]', 'Staff:i:[Measures].[Кількість працівників]' })
$pr = @(@{ Name = 'YearFrom'; Type = 'Integer'; Prompt = 'Рік з'; Static = (2007..2025 | ForEach-Object { , @($_, "$_") }); Def = '2015' })
$yf = @{ Expr = '=CInt(Left(Fields!Year.Value,4))'; Op = 'GreaterThanOrEqual'; Value = '=Parameters!YearFrom.Value' }
$chart = Chart 'chCube' 'DS_Cube' 0 1.7 16.2 7.2 @{ Title = 'ФОП та ковзне середнє (3 періоди), млн грн — дані куба'; Cat = '=Fields!Year.Value'; CatInterval = 2; Legend = $true; Filter = $yf
  Series = @(@{ Name = 'ФОП'; Y = '=Sum(Fields!Payroll.Value)/1000000'; Type = 'Column'; Color = '#2F75B5' }, @{ Name = 'Ковзне середнє'; Y = '=Sum(Fields!MovAvg.Value)/1000000'; Type = 'Line'; Color = '#F0A30A' }); ValFmt = 'N0' }
$sub = '<Subreport Name="srCities"><ReportName>08_Sub_DepartmentsByCity</ReportName><Top>1.7cm</Top><Left>16.6cm</Left><Height>7.2cm</Height><Width>9.2cm</Width><Style><Border><Color>#C9D3E0</Color><Style>Solid</Style></Border></Style></Subreport>'
$cols = @(
  @{ H = 'Рік (клік — дашборд) ▲▼'; S = '=Fields!Year.Value'; E = '=Fields!Year.Value'; W = 6.0; Drill = @{ Report = '06_HR_Dashboard'; Param = 'Year'; Value = '=CInt(Left(Fields!Year.Value,4))' } },
  @{ H = 'ФОП, грн ▲▼'; S = '=Fields!Payroll.Value'; E = '=Fields!Payroll.Value'; W = 5.0; F = 'N0'; A = 'Right' },
  @{ H = 'Ковзне середнє ФОП'; E = '=Fields!MovAvg.Value'; W = 5.0; F = 'N0'; A = 'Right' },
  @{ H = 'Середня зарплата'; E = '=Fields!AvgSalary.Value'; W = 4.6; F = 'N2'; A = 'Right' },
  @{ H = 'Працівників (Distinct Count)'; E = '=Fields!Staff.Value'; W = 5.2; F = 'N0'; A = 'Right' })
$body = (Title 'Аналітика кадрів з OLAP-куба' 'Джерело: куб HR_OLAP (Analysis Services), MDX-запит; підзвіт — підрозділи за містами; клік по року відкриває дашборд (drill-through)' 25.8) + $chart + $sub +
  (Table 'tblCube' 'DS_Cube' 0 9.3 $cols @{ Filter = $yf })
Report '07_OLAP_Cube.rdl' $ds $pr $body 17 29.7 21 'White' 'Аналітика з куба'

# ================================================================ Джерела даних і проєкт
$rdsT = @'
<?xml version="1.0" encoding="utf-8"?>
<RptDataSource xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" Name="@NAME@">
  <ConnectionProperties>
    <Extension>SQL</Extension>
    <ConnectString>Data Source=@SRV@;Initial Catalog=@NAME@</ConnectString>
    <IntegratedSecurity>true</IntegratedSecurity>
  </ConnectionProperties>
  <DataSourceID>@ID@</DataSourceID>
</RptDataSource>
'@
foreach ($k in 'HR_OLTP', 'HR_DW') { Save "$k.rds" ($rdsT.Replace('@NAME@', $k).Replace('@SRV@', $Server).Replace('@ID@', $dsGuid[$k])) }
# спільне джерело даних, підключене до OLAP-куба (Analysis Services, MDX)
Save 'HR_OLAP.rds' ($rdsT.Replace('<Extension>SQL</Extension>', '<Extension>OLEDB-MD</Extension>').Replace('Data Source=@SRV@;', 'Data Source=@SRV@;Provider=MSOLAP;').Replace('@NAME@', 'HR_OLAP').Replace('@SRV@', $Server).Replace('@ID@', $dsGuid['HR_OLAP']))
$reports = Get-ChildItem $Out -Filter *.rdl | Sort-Object Name
$cfg = ''
foreach ($c in 'Debug', 'DebugLocal', 'Release') {
  $cfg += "  <PropertyGroup Condition=`" '`$(Configuration)' == '$c' `">`n    <FullPath>$c</FullPath>`n    <OutputPath>bin\$c</OutputPath>`n    <ErrorLevel>2</ErrorLevel>`n    <OverwriteDatasets>False</OverwriteDatasets>`n    <OverwriteDataSources>False</OverwriteDataSources>`n    <TargetServerVersion>SSRS2016</TargetServerVersion>`n    <Platform>Win32</Platform>`n    <TargetReportFolder>HR_Reports</TargetReportFolder>`n    <TargetDatasetFolder>Datasets</TargetDatasetFolder>`n    <TargetDatasourceFolder>Data Sources</TargetDatasourceFolder>`n    <TargetReportPartFolder>Report Parts</TargetReportPartFolder>`n    <TargetServerURL>http://localhost/reportserver</TargetServerURL>`n  </PropertyGroup>`n"
}
$proj = "<?xml version=`"1.0`" encoding=`"utf-8`"?>`n<Project ToolsVersion=`"Current`" xmlns=`"http://schemas.microsoft.com/developer/msbuild/2003`">`n$cfg  <PropertyGroup>`n    <DataSources>@(DataSource)</DataSources>`n    <DataSets>@(DataSet)</DataSets>`n    <Reports>@(Report)</Reports>`n  </PropertyGroup>`n  <ItemGroup>`n    <DataSource Include=`"HR_DW.rds`" />`n    <DataSource Include=`"HR_OLAP.rds`" />`n    <DataSource Include=`"HR_OLTP.rds`" />`n  </ItemGroup>`n  <ItemGroup>`n" +
  (($reports | ForEach-Object { "    <Report Include=`"$($_.Name)`" />`n" }) -join '') + "  </ItemGroup>`n  <Import Project=`"`$(MSBuildExtensionsPath)\Reporting Services\Microsoft.ReportingServices.MSBuilder.targets`" />`n</Project>"
Save 'HR_Reports.rptproj' $proj
$pg = '{5C1E0B7A-2D4F-4B7E-9A31-6D8F0C2E7A10}'
$sln = "Microsoft Visual Studio Solution File, Format Version 12.00`n# Visual Studio Version 17`nVisualStudioVersion = 17.14.36518.9 d17.14`nMinimumVisualStudioVersion = 10.0.40219.1`nProject(`"{F14B399A-7131-4C87-9E4B-1186C45EF12D}`") = `"HR_Reports`", `"HR_Reports\HR_Reports.rptproj`", `"$pg`"`nEndProject`nGlobal`n`tGlobalSection(SolutionConfigurationPlatforms) = preSolution`n`t`tDebug|Default = Debug|Default`n`t`tDebugLocal|Default = DebugLocal|Default`n`t`tRelease|Default = Release|Default`n`tEndGlobalSection`n`tGlobalSection(ProjectConfigurationPlatforms) = postSolution`n`t`t$pg.Debug|Default.ActiveCfg = Debug`n`t`t$pg.Debug|Default.Build.0 = Debug`n`t`t$pg.Debug|Default.Deploy.0 = Debug`n`t`t$pg.DebugLocal|Default.ActiveCfg = DebugLocal`n`t`t$pg.DebugLocal|Default.Build.0 = DebugLocal`n`t`t$pg.Release|Default.ActiveCfg = Release`n`t`t$pg.Release|Default.Build.0 = Release`n`t`t$pg.Release|Default.Deploy.0 = Release`n`tEndGlobalSection`n`tGlobalSection(SolutionProperties) = preSolution`n`t`tHideSolutionNode = FALSE`n`tEndGlobalSection`nEndGlobal`n"
[IO.File]::WriteAllText((Join-Path (Split-Path -Parent $Out) 'HR_Reports.sln'), $sln, $enc)
Write-Host "Готово: $Out"
