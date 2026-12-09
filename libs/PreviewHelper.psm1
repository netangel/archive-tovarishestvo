#
#   Превью для просмотрщика и учётные данные скана
#
#   Превью — уменьшенная копия PNG шириной до 2000 px в формате WebP. Страница чертежа
#   показывает его сразу, а полный PNG догружает только при увеличении.
#   Превью лежит в папке Thumbnails рядом с превью 400 px: <имя png>_2000.webp.
#   Если PNG уже не шире 2000 px, превью делается в том же размере (только другой формат).
#
#   Учётные данные берутся из обработанного TIF и размеров файлов:
#     ScanInfo  = { WidthPx, HeightPx, Dpi, PageCount }
#     FileSizes = { Tif, Png }  — байты
#   Тот же код работает на Windows, на NAS и на Linux: нужен vips (предпочтительно)
#   или ImageMagick.
#

Import-Module (Join-Path $PSScriptRoot "ToolsHelper.psm1") -Force

$PreviewWidth = 2000
$PreviewQuality = 80

# Имя превью для PNG: "a.png" -> "a_2000.webp"
function Get-PreviewFileName {
    param (
        [Parameter(Mandatory)]
        [string]$PngFile,
        [int]$Width = $PreviewWidth
    )
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($PngFile)
    return "${baseName}_${Width}.webp"
}

# Папка превью внутри папки чертежей. На диске она может называться
# Thumbnails или thumbnails: берём существующую, иначе создаём Thumbnails
function Get-ThumbnailsPath {
    param (
        [Parameter(Mandatory)]
        [string]$DirectoryPath,
        [switch]$Create
    )
    $existing = Get-ChildItem -LiteralPath $DirectoryPath -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ieq 'thumbnails' } |
        Select-Object -First 1
    if ($existing) {
        return $existing.FullName
    }
    $path = Join-Path $DirectoryPath 'Thumbnails'
    if ($Create) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    return $path
}

# Какой инструмент доступен: vips, magick (ImageMagick 7) или convert (ImageMagick 6, не на Windows)
function Get-ImageTool {
    if ((Test-CommandExists 'vipsthumbnail') -and (Test-CommandExists 'vipsheader')) {
        return 'vips'
    }
    if (Test-CommandExists 'magick') {
        return 'magick'
    }
    # На Windows convert.exe — системная утилита, а не ImageMagick
    if (-not $IsWindows -and (Test-CommandExists 'convert') -and (Test-CommandExists 'identify')) {
        return 'convert'
    }
    throw "Не найден ни vips, ни ImageMagick: нужен один из них для превью и чтения TIF"
}

# Делает превью из PNG. Пишет во временный файл и переименовывает,
# чтобы прерванный запуск не оставил битое превью
function New-PreviewImage {
    param (
        [Parameter(Mandatory)]
        [string]$InputPath,
        [Parameter(Mandatory)]
        [string]$OutputPath,
        [int]$Width = $PreviewWidth,
        [int]$Quality = $PreviewQuality,
        [string]$Tool = (Get-ImageTool)
    )

    $inputFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InputPath)
    $outputFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    $tempFull = [System.IO.Path]::ChangeExtension($outputFull, '.part.webp')

    # "2000x>" — уменьшать до 2000 px по ширине, но не увеличивать
    $size = "${Width}x>"
    switch ($Tool) {
        'vips' {
            $output = & vipsthumbnail $inputFull --size $size -o "${tempFull}[Q=$Quality,strip]" 2>&1
        }
        'magick' {
            $output = & magick $inputFull -resize $size -strip -quality $Quality $tempFull 2>&1
        }
        'convert' {
            $output = & convert $inputFull -resize $size -strip -quality $Quality $tempFull 2>&1
        }
        default { throw "Неизвестный инструмент: $Tool" }
    }

    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tempFull)) {
        Remove-Item -LiteralPath $tempFull -ErrorAction SilentlyContinue
        throw "Не получилось сделать превью для ${inputFull}: $output"
    }
    Move-Item -LiteralPath $tempFull -Destination $outputFull -Force
}

# Размер в пикселях, DPI и число страниц TIF. DPI = $null, если в файле его нет
function Get-ScanInfo {
    param (
        [Parameter(Mandatory)]
        [string]$TifPath,
        [string]$Tool = (Get-ImageTool)
    )

    $tifFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($TifPath)

    if ($Tool -eq 'vips') {
        $lines = & vipsheader -a $tifFull 2>$null
        if ($LASTEXITCODE -ne 0) {
            throw "Не получилось прочитать TIF: $tifFull"
        }
        $fields = @{}
        foreach ($line in $lines) {
            if ($line -match '^([\w-]+):\s*(.*)$') {
                $fields[$Matches[1]] = $Matches[2].Trim()
            }
        }
        $width = [int]$fields['width']
        $height = [int]$fields['height']
        $pages = if ($fields['n-pages']) { [int]$fields['n-pages'] } else { 1 }
        # vips хранит разрешение в пикселях на миллиметр
        $dpi = if ($fields['xres']) { [double]::Parse($fields['xres'], [cultureinfo]::InvariantCulture) * 25.4 } else { 0 }
    }
    else {
        # ImageMagick 7: "magick identify", ImageMagick 6: "identify"
        $exe = if ($Tool -eq 'magick') { 'magick' } else { 'identify' }
        $exeArgs = @(if ($Tool -eq 'magick') { 'identify' }) + @('-ping', '-units', 'PixelsPerInch', '-format', '%w %h %x\n', $tifFull)
        $lines = @(& $exe @exeArgs 2>$null | Where-Object { $_ -match '\S' })
        if ($LASTEXITCODE -ne 0 -or $lines.Count -eq 0) {
            throw "Не получилось прочитать TIF: $tifFull"
        }
        $parts = $lines[0] -split '\s+'
        $width = [int]$parts[0]
        $height = [int]$parts[1]
        $pages = $lines.Count
        $dpi = if ($parts[2] -match '^[\d.]+') { [double]::Parse($Matches[0], [cultureinfo]::InvariantCulture) } else { 0 }
    }

    # Меньше 50 dpi — значит, разрешение в файле не записано (vips подставляет 1 px/мм)
    $dpiValue = if ($dpi -ge 50) { [int][math]::Round($dpi) } else { $null }

    return [PSCustomObject][ordered]@{
        WidthPx   = $width
        HeightPx  = $height
        Dpi       = $dpiValue
        PageCount = $pages
    }
}

# Страницы многостраничного чертежа, кроме первой. В старых JSON одна страница
# записана строкой, а не массивом — приводим к массиву
function Get-PngFilePages {
    param ([PSCustomObject]$FileData)
    if (-not $FileData.PSObject.Properties['PngFilePages']) {
        return , @()
    }
    return , @(@($FileData.PngFilePages) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

# Какие превью для чертежа нужно сделать: список { Input, Output }.
# Отсутствующие PNG пропускаются: о них сообщает Update-ArchiveFileData
function Get-MissingPreviews {
    param (
        [Parameter(Mandatory)]
        [PSCustomObject]$FileData,
        [Parameter(Mandatory)]
        [string]$DirectoryPath,
        [switch]$Force
    )

    $thumbnailsPath = Get-ThumbnailsPath -DirectoryPath $DirectoryPath
    $pngFiles = @($FileData.PngFile) + (Get-PngFilePages $FileData) | Where-Object { $_ }

    foreach ($png in $pngFiles) {
        $pngPath = Join-Path $DirectoryPath $png
        $output = Join-Path $thumbnailsPath (Get-PreviewFileName $png)
        if ((Test-Path -LiteralPath $pngPath) -and ($Force -or -not (Test-Path -LiteralPath $output))) {
            [PSCustomObject]@{ Input = $pngPath; Output = $output }
        }
    }
}

function Set-DataProperty {
    param ([PSCustomObject]$Object, [string]$Name, $Value)
    if ($Object.PSObject.Properties[$Name]) {
        $Object.$Name = $Value
    }
    else {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
    }
}

function Remove-DataProperty {
    param ([PSCustomObject]$Object, [string]$Name)
    if ($Object.PSObject.Properties[$Name]) {
        $Object.PSObject.Properties.Remove($Name)
    }
}

# Записывает в метаданные чертежа ссылки на готовые превью, ScanInfo и FileSizes.
# Файлы не создаёт: ссылается только на превью, которые уже лежат на диске.
# Возвращает { Changed, Problems }; FileData меняется на месте
function Update-ArchiveFileData {
    param (
        [Parameter(Mandatory)]
        [PSCustomObject]$FileData,
        [Parameter(Mandatory)]
        [string]$DirectoryPath,
        [string]$Tool
    )

    $before = $FileData | ConvertTo-Json -Depth 10 -Compress
    $problems = [System.Collections.Generic.List[string]]::new()
    $thumbnailsPath = Get-ThumbnailsPath -DirectoryPath $DirectoryPath

    # Превью первой страницы — в общем списке Thumbnails, рядом с "400"
    if (-not $FileData.PSObject.Properties['Thumbnails'] -or $null -eq $FileData.Thumbnails) {
        Set-DataProperty $FileData 'Thumbnails' ([PSCustomObject]@{})
    }
    $mainPreview = if ($FileData.PngFile) { Get-PreviewFileName $FileData.PngFile } else { $null }
    if ($mainPreview -and (Test-Path -LiteralPath (Join-Path $thumbnailsPath $mainPreview))) {
        Set-DataProperty $FileData.Thumbnails '2000' $mainPreview
    }
    else {
        Remove-DataProperty $FileData.Thumbnails '2000'
    }

    # Превью остальных страниц — массив в том же порядке, что PngFilePages
    $pages = Get-PngFilePages $FileData
    if ($pages.Count -gt 0) {
        $pagePreviews = [string[]]@($pages | ForEach-Object { Get-PreviewFileName $_ })
        $allExist = @($pagePreviews | Where-Object { -not (Test-Path -LiteralPath (Join-Path $thumbnailsPath $_)) }).Count -eq 0
        if ($allExist) {
            Set-DataProperty $FileData 'PngFilePagesPreview' $pagePreviews
        }
        else {
            Remove-DataProperty $FileData 'PngFilePagesPreview'
            $problems.Add("нет превью для части страниц")
        }
    }
    else {
        Remove-DataProperty $FileData 'PngFilePagesPreview'
    }

    # Учётные данные из TIF и размеры файлов
    $tifPath = if ($FileData.ResultFileName) { Join-Path $DirectoryPath $FileData.ResultFileName } else { $null }
    $pngPath = if ($FileData.PngFile) { Join-Path $DirectoryPath $FileData.PngFile } else { $null }
    $tifItem = if ($tifPath) { Get-Item -LiteralPath $tifPath -ErrorAction SilentlyContinue } else { $null }
    $pngItem = if ($pngPath) { Get-Item -LiteralPath $pngPath -ErrorAction SilentlyContinue } else { $null }

    if ($tifItem) {
        try {
            if (-not $Tool) { $Tool = Get-ImageTool }
            Set-DataProperty $FileData 'ScanInfo' (Get-ScanInfo -TifPath $tifItem.FullName -Tool $Tool)
        }
        catch {
            $problems.Add("TIF не читается: $($FileData.ResultFileName)")
        }
    }
    else {
        $problems.Add("нет TIF: $($FileData.ResultFileName)")
    }
    if (-not $pngItem) {
        $problems.Add("нет PNG: $($FileData.PngFile)")
    }

    $sizes = [ordered]@{}
    if ($tifItem) { $sizes.Tif = $tifItem.Length }
    if ($pngItem) { $sizes.Png = $pngItem.Length }
    if ($sizes.Count -gt 0) {
        Set-DataProperty $FileData 'FileSizes' ([PSCustomObject]$sizes)
    }
    else {
        Remove-DataProperty $FileData 'FileSizes'
    }

    # Число страниц в TIF должно совпадать с числом PNG
    if ($FileData.PSObject.Properties['ScanInfo'] -and $FileData.ScanInfo.PageCount -ne (1 + $pages.Count)) {
        $problems.Add("страниц в TIF: $($FileData.ScanInfo.PageCount), PNG: $(1 + $pages.Count)")
    }

    $after = $FileData | ConvertTo-Json -Depth 10 -Compress
    return [PSCustomObject]@{
        Changed  = ($before -cne $after)
        Problems = $problems.ToArray()
    }
}

# Для обработки новых сканов: делает недостающие превью и обновляет метаданные
function Update-FilePreviewsAndScanInfo {
    param (
        [Parameter(Mandatory)]
        [PSCustomObject]$FileData,
        [Parameter(Mandatory)]
        [string]$DirectoryPath
    )

    $tool = Get-ImageTool
    $null = Get-ThumbnailsPath -DirectoryPath $DirectoryPath -Create
    foreach ($job in @(Get-MissingPreviews -FileData $FileData -DirectoryPath $DirectoryPath)) {
        New-PreviewImage -InputPath $job.Input -OutputPath $job.Output -Tool $tool
    }
    $result = Update-ArchiveFileData -FileData $FileData -DirectoryPath $DirectoryPath -Tool $tool
    foreach ($problem in $result.Problems) {
        Write-Warning "$($FileData.OriginalName): $problem"
    }
    return $FileData
}

Export-ModuleMember -Function Get-PreviewFileName, Get-ThumbnailsPath, Get-ImageTool, New-PreviewImage,
    Get-ScanInfo, Get-PngFilePages, Get-MissingPreviews, Update-ArchiveFileData, Update-FilePreviewsAndScanInfo
