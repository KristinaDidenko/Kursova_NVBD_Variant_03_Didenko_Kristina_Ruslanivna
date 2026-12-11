# build_note.ps1 - збирає пояснювальну записку (.docx) з Markdown-частин у папці parts\
# Без Word / Python / pandoc: документ формується як OpenXML (System.IO.Compression).
param(
    [string]$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$Out  = (Join-Path $PSScriptRoot 'Poyasnyuvalna_zapyska_NVBD_Variant_07.docx')
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$NoteDir = $PSScriptRoot
$utf8 = New-Object Text.UTF8Encoding($false)

# ---------------------------------------------------------------- ER-діаграма
function New-ErDiagram([string]$path) {
    $W = 1700; $H = 1180
    $bmp = New-Object Drawing.Bitmap $W, $H
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
    $g.Clear([Drawing.Color]::White)
    $fh = New-Object Drawing.Font('Arial', 15, [Drawing.FontStyle]::Bold)
    $fa = New-Object Drawing.Font('Arial', 12)
    $fl = New-Object Drawing.Font('Arial', 12, [Drawing.FontStyle]::Italic)
    $pen = New-Object Drawing.Pen([Drawing.Color]::FromArgb(70, 70, 70), 2)
    $ent = [ordered]@{
        Departments        = @(40,  40, @('PK DepartmentID','DepartmentCode (UK)','DepartmentName (UK)','FK ParentDepartmentID','FK ManagerEmployeeID','City','IsActive'))
        Positions          = @(1140, 40, @('PK PositionID','PositionName (UK)','Category','MinSalary','MaxSalary'))
        TerminationReasons = @(40, 400, @('PK TerminationReasonID','ReasonName','IsVoluntary'))
        Employees          = @(600, 400, @('PK EmployeeID','PersonnelNumber (UK)','LastName, FirstName, MiddleName','Gender, BirthDate, Phone, Email, City','HireDate','TerminationDate','FK TerminationReasonID','FK DepartmentID','FK PositionID','Salary'))
        PositionHistory    = @(40, 800, @('PK HistoryID','FK EmployeeID','FK DepartmentID','FK PositionID','Salary','StartDate, EndDate','ChangeReason'))
        Vacations          = @(600, 800, @('PK VacationID','FK EmployeeID','FK VacationTypeID','StartDate, EndDate','DaysCount (обчислюваний)','Status, RequestDate'))
        PayrollAccruals    = @(1140, 800, @('PK AccrualID','FK EmployeeID','FK DepartmentID, PositionID','PeriodStart (UK з EmployeeID)','WorkedDays','BaseAmount, BonusAmount','GrossAmount (обчислюваний)'))
        VacationTypes      = @(1140, 400, @('PK VacationTypeID','TypeName (UK)','IsPaid','MaxDaysPerYear'))
    }
    $bw = 520; $rect = @{}
    foreach ($k in $ent.Keys) {
        $v = $ent[$k]; $h = 40 + 26 * $v[2].Count
        $rect[$k] = New-Object Drawing.Rectangle($v[0], $v[1], $bw, $h)
    }
    function Mid($r) { New-Object Drawing.Point(($r.X + [int]($r.Width/2)), ($r.Y + [int]($r.Height/2))) }
    $links = @(
        @('Departments','Employees','1 : N'), @('Positions','Employees','1 : N'),
        @('TerminationReasons','Employees','0..1 : N'), @('Employees','PositionHistory','1 : N'),
        @('Employees','Vacations','1 : N'), @('Employees','PayrollAccruals','1 : N'),
        @('VacationTypes','Vacations','1 : N'), @('Departments','PositionHistory','1 : N'))
    foreach ($l in $links) {
        $a = Mid $rect[$l[0]]; $b = Mid $rect[$l[1]]
        $g.DrawLine($pen, $a, $b)
    }
    foreach ($k in $ent.Keys) {
        $r = $rect[$k]
        $g.FillRectangle([Drawing.Brushes]::White, $r)
        $g.FillRectangle((New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(31, 78, 121))), $r.X, $r.Y, $r.Width, 36)
        $g.DrawString($k, $fh, [Drawing.Brushes]::White, $r.X + 10, $r.Y + 6)
        $g.DrawRectangle($pen, $r)
        $y = $r.Y + 44
        foreach ($a in $ent[$k][2]) { $g.DrawString($a, $fa, [Drawing.Brushes]::Black, $r.X + 10, $y); $y += 26 }
    }
    foreach ($l in @()) {
        $a = Mid $rect[$l[0]]; $b = Mid $rect[$l[1]]
        $mx = [int](($a.X + $b.X) / 2); $my = [int](($a.Y + $b.Y) / 2)
        $sz = $g.MeasureString($l[2], $fl)
        $g.FillRectangle([Drawing.Brushes]::White, $mx - 4, $my - 2, $sz.Width, $sz.Height)
        $g.DrawString($l[2], $fl, [Drawing.Brushes]::DarkRed, $mx, $my)
    }
    $g.Dispose(); $bmp.Save($path, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}
$erPath = Join-Path $NoteDir 'er_diagram.png'
New-ErDiagram $erPath

# ---------------------------------------------------------------- допоміжне
function Esc([string]$s) { [Security.SecurityElement]::Escape($s) }
function Run([string]$t, [bool]$bold = $false, [bool]$code = $false, [int]$sz = 0) {
    $rp = ''
    if ($code) { $rp += '<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:cs="Courier New" w:eastAsia="Courier New"/>'; if ($sz -eq 0) { $sz = 24 } }
    if ($bold) { $rp += '<w:b/>' }
    if ($sz -gt 0) { $rp += "<w:sz w:val=`"$sz`"/><w:szCs w:val=`"$sz`"/>" }
    if ($rp) { $rp = "<w:rPr>$rp</w:rPr>" }
    "<w:r>$rp<w:t xml:space=`"preserve`">$(Esc $t)</w:t></w:r>"
}
function Inline([string]$text, [int]$sz = 0, [bool]$allBold = $false) {
    $sb = New-Object Text.StringBuilder
    $parts = [regex]::Split($text, '(`[^`]+`|\*\*[^*]+\*\*)')
    foreach ($p in $parts) {
        if ($p -eq '') { continue }
        if ($p.StartsWith('`')) { [void]$sb.Append((Run $p.Trim('`') $allBold $true $(if ($sz) { $sz } else { 0 }))) }
        elseif ($p.StartsWith('**')) { [void]$sb.Append((Run $p.Substring(2, $p.Length - 4) $true $false $sz)) }
        else { [void]$sb.Append((Run $p $allBold $false $sz)) }
    }
    $sb.ToString()
}
$script:pendingBreak = $false
function Para([string]$runs, [string]$ppr = '', [string]$style = '') {
    $pp = ''
    if ($style) { $pp += "<w:pStyle w:val=`"$style`"/>" }
    if ($script:pendingBreak) { $pp += '<w:pageBreakBefore/>'; $script:pendingBreak = $false }
    $pp += $ppr
    "<w:p><w:pPr>$pp</w:pPr>$runs</w:p>"
}

$body = New-Object Text.StringBuilder
$media = New-Object Collections.ArrayList     # @{Name; Path}
$headings = New-Object Collections.ArrayList  # @{Level; Text}
$script:estLines = 0.0; $script:estPages = 0.0
$chapter = $null; $figN = 0; $tabN = 0; $imgId = 0

# ---------------------------------------------------------------- розбір md
function Add-Code([string[]]$lines) {
    foreach ($ln in $lines) {
        $t = $ln.Replace("`t", '    ')
        $r = "<w:r><w:rPr><w:rFonts w:ascii=`"Courier New`" w:hAnsi=`"Courier New`" w:cs=`"Courier New`" w:eastAsia=`"Courier New`"/><w:sz w:val=`"18`"/><w:szCs w:val=`"18`"/></w:rPr><w:t xml:space=`"preserve`">$(Esc $t)</w:t></w:r>"
        [void]$body.Append((Para $r '<w:keepLines/><w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/><w:ind w:left="0" w:firstLine="0"/><w:jc w:val="left"/><w:shd w:val="clear" w:color="auto" w:fill="F2F2F2"/>'))
        $script:estLines += [math]::Max(1, [math]::Ceiling($t.Length / 84.0)) * 0.46 / 0.852   # у «рядках основного тексту»
    }
    [void]$body.Append((Para '' '<w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/>'))
}

function Add-Table([string[]]$rows, [string]$caption) {
    $script:tabN++
    $num = if ($chapter) { "$chapter.$script:tabN" } else { "$script:tabN" }
    if ($caption) {
        [void]$body.Append((Para (Run "Таблиця $num – $caption") '<w:keepNext/><w:spacing w:before="200" w:after="80" w:line="240" w:lineRule="auto"/><w:ind w:firstLine="0"/><w:jc w:val="left"/>'))
        $script:estLines += 2
    }
    $cells = @()
    foreach ($r in $rows) {
        $c = $r.Trim().Trim('|') -split '(?<!\\)\|' | ForEach-Object { $_.Trim().Replace('\|', '|') }
        $cells += , @($c)
    }
    $hdr = $cells[0]; $data = @($cells | Select-Object -Skip 2)
    $n = $hdr.Count
    $w = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $m = $hdr[$i].Length
        foreach ($d in $data) { if ($i -lt $d.Count -and $d[$i].Length -gt $m) { $m = $d[$i].Length } }
        $w[$i] = [math]::Min(55, [math]::Max(7, [math]::Sqrt($m) * 5 + 3))
    }
    $tot = ($w | Measure-Object -Sum).Sum
    $dxa = @(); for ($i = 0; $i -lt $n; $i++) { $dxa += [int](9354 * $w[$i] / $tot) }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append('<w:tbl><w:tblPr><w:tblW w:w="9354" w:type="dxa"/><w:tblBorders>')
    foreach ($e in 'top','left','bottom','right','insideH','insideV') { [void]$sb.Append("<w:$e w:val=`"single`" w:sz=`"4`" w:space=`"0`" w:color=`"000000`"/>") }
    [void]$sb.Append('</w:tblBorders><w:tblLayout w:type="fixed"/><w:tblCellMar><w:left w:w="85" w:type="dxa"/><w:right w:w="85" w:type="dxa"/></w:tblCellMar></w:tblPr><w:tblGrid>')
    foreach ($d in $dxa) { [void]$sb.Append("<w:gridCol w:w=`"$d`"/>") }
    [void]$sb.Append('</w:tblGrid>')
    $rowLines = 0
    for ($ri = 0; $ri -lt ($data.Count + 1); $ri++) {
        $row = if ($ri -eq 0) { $hdr } else { $data[$ri - 1] }
        $isH = ($ri -eq 0)
        [void]$sb.Append('<w:tr><w:trPr><w:cantSplit/>' + $(if ($isH) { '<w:tblHeader/>' } else { '' }) + '</w:trPr>')
        $maxL = 1
        for ($ci = 0; $ci -lt $n; $ci++) {
            $txt = if ($ci -lt $row.Count) { $row[$ci] } else { '' }
            $shade = if ($isH) { '<w:shd w:val="clear" w:color="auto" w:fill="D9E2F3"/>' } else { '' }
            [void]$sb.Append("<w:tc><w:tcPr><w:tcW w:w=`"$($dxa[$ci])`" w:type=`"dxa`"/>$shade</w:tcPr>")
            [void]$sb.Append('<w:p><w:pPr><w:spacing w:before="20" w:after="20" w:line="240" w:lineRule="auto"/><w:ind w:firstLine="0"/><w:jc w:val="left"/></w:pPr>' + (Inline $txt 24 $isH) + '</w:p></w:tc>')
            $cl = [math]::Ceiling($txt.Length / [math]::Max(8, ($dxa[$ci] / 9354.0 * 80)))
            if ($cl -gt $maxL) { $maxL = $cl }
        }
        [void]$sb.Append('</w:tr>')
        $rowLines += $maxL
    }
    [void]$sb.Append('</w:tbl>')
    [void]$body.Append($sb.ToString())
    [void]$body.Append((Para '' '<w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/>'))
    $script:estLines += $rowLines * 0.5 / 0.852 + 1.5
}

function Add-Image([string]$alt, [string]$rel) {
    $p = Join-Path $Root $rel
    if (-not (Test-Path $p)) { $p = Join-Path $NoteDir (Split-Path $rel -Leaf) }
    if (-not (Test-Path $p)) { throw "Немає зображення: $rel" }
    $script:imgId++
    $ext = [IO.Path]::GetExtension($p).TrimStart('.').ToLower()
    $name = "image$($script:imgId).$ext"
    [void]$media.Add(@{ Name = $name; Path = $p; Id = "rIdImg$($script:imgId)" })
    $im = [Drawing.Image]::FromFile($p); $pw = $im.Width; $ph = $im.Height; $im.Dispose()
    $maxW = 15.0; $maxH = 7.0
    $wc = $maxW; $hc = $wc * $ph / $pw
    if ($hc -gt $maxH) { $hc = $maxH; $wc = $hc * $pw / $ph }
    $cx = [int64]($wc * 360000); $cy = [int64]($hc * 360000)
    $id = $script:imgId
    $d = "<w:r><w:drawing><wp:inline distT=`"0`" distB=`"0`" distL=`"0`" distR=`"0`"><wp:extent cx=`"$cx`" cy=`"$cy`"/><wp:docPr id=`"$id`" name=`"Picture $id`" descr=`"$(Esc $alt)`"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect=`"1`"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri=`"http://schemas.openxmlformats.org/drawingml/2006/picture`"><pic:pic><pic:nvPicPr><pic:cNvPr id=`"$id`" name=`"$name`"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=`"rIdImg$id`"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=`"0`" y=`"0`"/><a:ext cx=`"$cx`" cy=`"$cy`"/></a:xfrm><a:prstGeom prst=`"rect`"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
    [void]$body.Append((Para $d '<w:keepNext/><w:spacing w:before="120" w:after="60" w:line="240" w:lineRule="auto"/><w:ind w:firstLine="0"/><w:jc w:val="center"/>'))
    if ($alt.StartsWith("~")) { $script:estLines += ($hc + 0.8) / 0.852; return }
    $script:figN++
    $num = if ($chapter) { "$chapter.$script:figN" } else { "$script:figN" }
    [void]$body.Append((Para (Run "Рисунок $num – $alt") '<w:spacing w:before="0" w:after="200" w:line="240" w:lineRule="auto"/><w:ind w:firstLine="0"/><w:jc w:val="center"/>'))
    $script:estLines += ($hc + 1.6) / 0.852
}

$titleXml = {
    function C([string]$t, [int]$sz = 28, [bool]$b = $false, [int]$after = 0, [int]$before = 0) {
        Para (Run $t $b $false $sz) "<w:spacing w:before=`"$before`" w:after=`"$after`" w:line=`"276`" w:lineRule=`"auto`"/><w:ind w:firstLine=`"0`"/><w:jc w:val=`"center`"/>"
    }
    $x = ''
    $x += C 'МІНІСТЕРСТВО ОСВІТИ І НАУКИ УКРАЇНИ' 28 $false 120
    $x += C 'НАЦІОНАЛЬНИЙ УНІВЕРСИТЕТ «ЛЬВІВСЬКА ПОЛІТЕХНІКА»' 28 $false 2400
    $x += C 'З В І Т' 28 $false 240
    $x += C 'Курсової роботи' 28 $false 240
    $x += C 'з дисципліни: «Надвеликі бази даних»' 28 $false 240
    $x += C 'на тему: «Розробка інтелектуальної системи аналізу даних для предметної області "Облік кадрів"»' 28 $false 240
    $x += C 'Варіант № 7' 28 $false 1200
    $x += Para (Run 'Виконала: студентка групи ________' $false $false 28) '<w:spacing w:before="0" w:after="60" w:line="276" w:lineRule="auto"/><w:ind w:left="4536" w:firstLine="0"/><w:jc w:val="left"/>'
    $x += Para (Run '_ПІБ студента_' $false $false 28) '<w:spacing w:before="0" w:after="240" w:line="276" w:lineRule="auto"/><w:ind w:left="4536" w:firstLine="0"/><w:jc w:val="left"/>'
    $x += Para (Run 'Перевірив: доцент кафедри прикладної математики' $false $false 28) '<w:spacing w:before="0" w:after="60" w:line="276" w:lineRule="auto"/><w:ind w:left="4536" w:firstLine="0"/><w:jc w:val="left"/>'
    $x += Para (Run 'Любінський Б. Б.' $false $false 28) '<w:spacing w:before="0" w:after="2000" w:line="276" w:lineRule="auto"/><w:ind w:left="4536" w:firstLine="0"/><w:jc w:val="left"/>'
    $x += C 'Львів – 2026' 28 $false 0
    $x
}

# перший прохід: зібрати md-рядки у єдиний список
$all = New-Object Collections.ArrayList
foreach ($f in (Get-ChildItem (Join-Path $NoteDir 'parts') -Filter '*.md' | Sort-Object Name)) {
    foreach ($ln in [IO.File]::ReadAllLines($f.FullName, $utf8)) { [void]$all.Add($ln) }
}
foreach ($ln in $all) {
    if ($ln -match '^(#{1,2}) (.+)$') { [void]$headings.Add(@{ Level = $Matches[1].Length; Text = $Matches[2] }) }
}

$i = 0
while ($i -lt $all.Count) {
    $ln = $all[$i]
    if ($ln.Trim() -eq '') { $i++; continue }
    if ($ln -eq '{{title}}') { [void]$body.Append((& $titleXml)); $i++; continue }
    if ($ln -eq '{{pagebreak}}') { $script:pendingBreak = $true; $script:estPages = [math]::Ceiling(($script:estLines / 30.0) - 0.0001); $script:estLines = $script:estPages * 30; $i++; continue }
    if ($ln -eq '{{toc}}') {
        $first = $true
        $tocHeads = @($headings | Where-Object { $_.Text -ne 'ЗМІСТ' -and $_.Text -ne 'АНОТАЦІЯ' -and $_.Text -notlike 'ПЕРЕЛІК УМОВНИХ*' })
        foreach ($h in $tocHeads) {
            $ind = if ($h.Level -eq 2) { 567 } else { 0 }
            $runs = ''
            if ($first) { $runs += '<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \o "1-2" \h \z \u </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>'; $first = $false }
            $runs += (Run $h.Text)
            [void]$body.Append((Para $runs "<w:tabs><w:tab w:val=`"right`" w:leader=`"dot`" w:pos=`"9354`"/></w:tabs><w:spacing w:before=`"0`" w:after=`"60`" w:line=`"276`" w:lineRule=`"auto`"/><w:ind w:left=`"$ind`" w:firstLine=`"0`"/><w:jc w:val=`"left`"/>"))
        }
        [void]$body.Append('<w:p><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>')
        $script:estLines += $tocHeads.Count * 0.6
        $i++; continue
    }
    if ($ln -match '^\{\{code:(.+?)(?::(\d+)-(\d+))?\}\}$') {
        $cp = Join-Path $Root $Matches[1]
        $from = $Matches[2]; $to = $Matches[3]
        $lines = [IO.File]::ReadAllLines($cp, $utf8)
        if ($lines.Count -gt 0 -and $lines[0].StartsWith([string][char]0xFEFF)) { $lines[0] = $lines[0].Substring(1) }
        if ($from) { $lines = @($lines[([int]$from - 1)..([int]$to - 1)]) }
        Add-Code $lines
        $i++; continue
    }
    if ($ln.StartsWith('```')) {
        $buf = @(); $i++
        while ($i -lt $all.Count -and -not $all[$i].StartsWith('```')) { $buf += $all[$i]; $i++ }
        $i++; Add-Code $buf; continue
    }
    if ($ln -match '^Таблиця: (.+)$') {
        $cap = $Matches[1]; $i++
        $rows = @(); while ($i -lt $all.Count -and $all[$i].StartsWith('|')) { $rows += $all[$i]; $i++ }
        Add-Table $rows $cap; continue
    }
    if ($ln.StartsWith('|')) {
        $rows = @(); while ($i -lt $all.Count -and $all[$i].StartsWith('|')) { $rows += $all[$i]; $i++ }
        Add-Table $rows ''; continue
    }
    if ($ln -match '^!\[(.*)\]\((.+)\)$') { Add-Image $Matches[1] $Matches[2]; $i++; continue }
    if ($ln -match '^(#{1,3}) (.+)$') {
        $lvl = $Matches[1].Length; $txt = $Matches[2]
        if ($lvl -eq 1) {
            if ($txt -match '^(\d+) ') { $chapter = $Matches[1] } else { $chapter = $null }
            $figN = 0; $tabN = 0; $script:figN = 0; $script:tabN = 0
        }
        $sp = if ($lvl -eq 1) { '<w:spacing w:before="0" w:after="240" w:line="360" w:lineRule="auto"/>' } else { '<w:spacing w:before="240" w:after="120" w:line="360" w:lineRule="auto"/>' }
        [void]$body.Append((Para (Run $txt $true) "<w:keepNext/>$sp" "Heading$lvl"))
        $script:estLines += 2.5
        $i++; continue
    }
    if ($ln -match '^- (.+)$') {
        [void]$body.Append((Para ('<w:r><w:t>•</w:t></w:r><w:r><w:tab/></w:r>' + (Inline $Matches[1])) '<w:tabs><w:tab w:val="left" w:pos="1134"/></w:tabs><w:ind w:left="1134" w:hanging="425"/><w:jc w:val="both"/>'))
        $script:estLines += [math]::Ceiling($Matches[1].Length / 68.0)
        $i++; continue
    }
    # звичайний абзац
    [void]$body.Append((Para (Inline $ln) '<w:ind w:firstLine="709"/><w:jc w:val="both"/>'))
    $script:estLines += [math]::Ceiling($ln.Length / 74.0)
    $i++
}

# ---------------------------------------------------------------- частини пакета
$ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"'
$sect = '<w:sectPr><w:footerReference w:type="default" r:id="rIdFooter"/><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="851" w:bottom="1134" w:left="1701" w:header="567" w:footer="567" w:gutter="0"/><w:titlePg/></w:sectPr>'
$docXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' + "<w:document $ns><w:body>" + $body.ToString() + $sect + '</w:body></w:document>'

$styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">' +
 '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:cs="Times New Roman" w:eastAsia="Times New Roman"/><w:sz w:val="28"/><w:szCs w:val="28"/><w:lang w:val="uk-UA" w:eastAsia="uk-UA" w:bidi="ar-SA"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="0" w:line="360" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>' +
 '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>' +
 '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:jc w:val="center"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:bCs/><w:caps/></w:rPr></w:style>' +
 '<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:ind w:firstLine="709"/><w:jc w:val="left"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:bCs/></w:rPr></w:style>' +
 '<w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:ind w:firstLine="709"/><w:jc w:val="left"/><w:outlineLvl w:val="2"/></w:pPr><w:rPr><w:b/><w:bCs/><w:i/></w:rPr></w:style>' +
 '</w:styles>'

$footer = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:pPr><w:jc w:val="center"/><w:spacing w:line="240" w:lineRule="auto"/></w:pPr><w:r><w:rPr><w:sz w:val="24"/></w:rPr><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:rPr><w:sz w:val="24"/></w:rPr><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r><w:r><w:rPr><w:sz w:val="24"/></w:rPr><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:rPr><w:sz w:val="24"/></w:rPr><w:t>2</w:t></w:r><w:r><w:rPr><w:sz w:val="24"/></w:rPr><w:fldChar w:fldCharType="end"/></w:r></w:p></w:ftr>'
$settings = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:updateFields w:val="true"/><w:defaultTabStop w:val="709"/><w:compat><w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat></w:settings>'
$ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/><Default Extension="jpeg" ContentType="image/jpeg"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/><Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/></Types>'
$rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>'
$drel = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rIdSettings" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/><Relationship Id="rIdFooter" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>'
foreach ($m in $media) { $drel += "<Relationship Id=`"$($m.Id)`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image`" Target=`"media/$($m.Name)`"/>" }
$drel += '</Relationships>'

if (Test-Path $Out) { Remove-Item $Out -Force }
$zip = [IO.Compression.ZipFile]::Open($Out, 'Create')
function Add-Text($zip, [string]$name, [string]$text) {
    $e = $zip.CreateEntry($name, 'Optimal'); $s = $e.Open()
    $b = $utf8.GetBytes($text); $s.Write($b, 0, $b.Length); $s.Dispose()
}
Add-Text $zip '[Content_Types].xml' $ct
Add-Text $zip '_rels/.rels' $rels
Add-Text $zip 'word/document.xml' $docXml
Add-Text $zip 'word/styles.xml' $styles
Add-Text $zip 'word/settings.xml' $settings
Add-Text $zip 'word/footer1.xml' $footer
Add-Text $zip 'word/_rels/document.xml.rels' $drel
foreach ($m in $media) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $m.Path, "word/media/$($m.Name)", 'NoCompression') }
$zip.Dispose()

$pages = [math]::Ceiling($script:estLines / 30.0) + 1
Write-Host ("Файл: {0}  ({1:N0} КБ)" -f $Out, ((Get-Item $Out).Length / 1KB))
Write-Host ("Рисунків: {0}; орієнтовна кількість сторінок: ~{1}" -f $media.Count, $pages)
