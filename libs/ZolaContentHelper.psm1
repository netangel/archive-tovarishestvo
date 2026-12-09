# Правила читаемых названий чертежей.
# Важно: сравнение регистра нужно почти везде, поэтому -cmatch и -creplace.
$script:YearPattern = '^(18|19|20)\d\d$'
$script:SeriesPattern = '^(ШР|КС|РЛ|ПОО)$'          # серия из букв: ШР_51_…
$script:SubNumberPattern = '^(\d{1,2}|\p{L})$'      # 1399_1_…, 001_п_…
# Слова с заглавной буквы, которые не переводим в нижний регистр: люди, марки, места
$script:ProperNamePattern = '^(Мурман|Эльз|Грей[гс]|Бонжан|Клингер|Катерпил|Васильев|Букау|Вольф|Тивон|Нейше|Архангельск|Матросов|Запад$|Моряна|Касатк|Викстрем|Супериор|Граймарин|Рустон|Коммунист)'
$script:CompoundPattern = '(\p{L}{3,}но)(\p{Lu})(\p{Ll}+(?:ый|ий|ая|яя|ое|ее|ые|ие|ого|его|ой|ей|ом|ем|ых|их|ую|юю|ым|им|ным|ыми|ими))(?!\p{Ll})'

# Шифр листа содержит цифру и не содержит обычного слова: 001а, ВН05-92-1, КМ-42б-005
function Test-DrawingCode([string]$Part) {
    return ($Part -cmatch '\d') -and ($Part -cnotmatch '\p{Ll}{3}')
}

# Разбирает имя файла на номер листа и смысловые части, отбрасывая год в конце
function Split-DrawingName([string]$Name) {
    $clean = $Name.Trim()
    $clean = $clean -replace '(\.(tiff?|pdf|png))+$', ''
    $clean = $clean -replace '^\((дубль|оригинал)\)', ''
    $clean = $clean -replace '_\(оригинал\)', '_'
    $clean = $clean -replace '\s*\((\d+|без нумерации)\)$', ''
    $clean = $clean -replace '_((?:18|19|20)\d\d)\(лист\s*(\d+)\)$', '_Лист $2_$1'

    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($part in $clean.Split('_')) {
        $trimmed = $part.Trim()
        if ($trimmed) { $parts.Add($trimmed) }
    }

    $number = [System.Collections.Generic.List[string]]::new()
    if ($parts.Count -gt 1 -and ((Test-DrawingCode $parts[0]) -or $parts[0] -cmatch $script:SeriesPattern)) {
        # В ШР_100_… и 02_4976-6_… после первой части идёт второй шифр
        $hasSecondCode = $parts[0] -cmatch $script:SeriesPattern -or $parts[0] -cmatch '^\d{2}$'
        $number.Add($parts[0])
        $parts.RemoveAt(0)
        while ($number.Count -lt 3 -and $parts.Count -gt 1 -and
            ($parts[0] -cmatch $script:SubNumberPattern -or ($hasSecondCode -and (Test-DrawingCode $parts[0])))) {
            $number.Add($parts[0])
            $parts.RemoveAt(0)
        }
    }

    # В некоторых именах год повторяется: _1951_1951
    while ($parts.Count -gt 1 -and $parts[$parts.Count - 1] -cmatch $script:YearPattern) {
        $parts.RemoveAt($parts.Count - 1)
    }

    return [PSCustomObject]@{
        Number = $number -join '-'
        Parts  = $parts.ToArray()
    }
}

function Split-DrawingNameWords([string]$Part) {
    $result = $Part -creplace $script:CompoundPattern, {
        $_.Groups[1].Value + '-' + $_.Groups[2].Value.ToLowerInvariant() + $_.Groups[3].Value
    }
    $result = $result -creplace '(\p{Ll})(\p{Lu})', '$1 $2'               # БотДля -> Бот Для
    $result = $result -creplace '(\p{Lu})(\p{Lu}\p{Ll})', '$1 $2'         # ВГрузовую -> В Грузовую
    $result = $result -creplace '(\p{Ll}{2})(\d)', '$1 $2'                # Диам18 -> Диам 18, но М12 не трогаем
    $result = $result -creplace '(\d)(\p{Lu}\p{Ll}|\p{Ll}{2})', '$1 $2'   # 17Комнат -> 17 Комнат
    $result = $result -creplace '(\d)(м|т|л\.с\.)(?!\p{L})', '$1 $2'      # 8,8м -> 8,8 м
    $result = $result -creplace '(\p{L})№', '$1 №'
    return ($result -replace '\s+', ' ').Trim()
}

function ConvertTo-LowerCommonWord([string]$Word) {
    $bare = $Word -replace '[,.;:]$', ''
    $isPreposition = $bare -cmatch '^[ВИСКОУ]$'
    $isCommonWord = ($bare -cmatch '^\p{Lu}\p{Ll}+$') -and ($bare -cnotmatch $script:ProperNamePattern)
    if ($isPreposition -or $isCommonWord) { return $Word.ToLowerInvariant() }
    return $Word
}

function ConvertTo-CapitalizedText([string]$Text) {
    if (-not $Text) { return $Text }
    return $Text.Substring(0, 1).ToUpperInvariant() + $Text.Substring(1)
}

function ConvertTo-DrawingTitle {
    <#
    .SYNOPSIS
    Делает читаемое название чертежа из имени файла.
    001_БотДляМурмана_ОбщееРасположение_1945.tif -> Бот Для Мурмана – Общее расположение
    Первая часть называет судно или изделие и сохраняет заглавные буквы,
    остальные части пишутся как обычные предложения.
    #>
    param ([string]$Name)

    $formatted = [System.Collections.Generic.List[string]]::new()
    foreach ($part in (Split-DrawingName $Name).Parts) {
        $words = @((Split-DrawingNameWords $part).Split(' '))
        if ($formatted.Count -gt 0 -and $words.Count -gt 1) {
            $words = @($words[0]) + @($words[1..($words.Count - 1)] | ForEach-Object { ConvertTo-LowerCommonWord $_ })
        }
        $formatted.Add((ConvertTo-CapitalizedText ($words -join ' ')))
    }

    $title = $formatted -join ' – '
    if ($title) { return $title }
    return $Name
}

function Get-DrawingNumber {
    param ([string]$Name)
    return (Split-DrawingName $Name).Number
}

# Ключ сортировки: числа сравниваются как числа, поэтому 2_… идёт раньше 10_…
function Get-DrawingSortKey {
    param ([string]$Name)
    $base = $Name -replace '(\.(tiff?|pdf|png))+$', ''
    return $base -creplace '\d+', { $_.Value.PadLeft(10, '0') }
}

#
#   Учётные данные для карточки чертежа: вес файлов, размер скана и листа.
#   Исходные числа (байты, пиксели, DPI) лежат в метаданных, здесь они только форматируются
#

# Разделитель тысяч — неразрывный пробел, независимо от настроек ICU
function Format-Thousands([long]$Value) {
    return $Value.ToString('#,0', [cultureinfo]::InvariantCulture).Replace(',', [char]0x00A0)
}

# Дробь с запятой. Без культуры ru-RU: на сервере сборки .NET может работать
# без языковых данных, и тогда ru-RU недоступна
function Format-Decimal([double]$Value) {
    return $Value.ToString('0.0', [cultureinfo]::InvariantCulture).Replace('.', ',')
}

# 2503924 -> "2,4 МБ"; 1024-кратные единицы, как в проводнике Windows
function Format-FileSize {
    param ([long]$Bytes)
    if ($Bytes -le 0) { return $null }
    if ($Bytes -lt 1MB) { return "{0} КБ" -f [math]::Max(1, [math]::Round($Bytes / 1KB)) }
    if ($Bytes -lt 1GB) { return (Format-Decimal ($Bytes / 1MB)) + ' МБ' }
    return (Format-Decimal ($Bytes / 1GB)) + ' ГБ'
}

# "13 821 × 7 010 px"
function Format-PixelSize {
    param ([int]$Width, [int]$Height)
    if ($Width -le 0 -or $Height -le 0) { return $null }
    return "$(Format-Thousands $Width) × $(Format-Thousands $Height) px"
}

# Размер листа по пикселям и DPI: "А4 · 210 × 297 мм" или просто "585 × 297 мм".
# Формат А0–А5 подписывается, если обе стороны отличаются от него не больше чем на 5 %
function Format-SheetSize {
    param ([int]$Width, [int]$Height, $Dpi)
    if ($Width -le 0 -or $Height -le 0 -or -not $Dpi -or $Dpi -lt 50) { return $null }

    $widthMm = [int][math]::Round($Width / $Dpi * 25.4)
    $heightMm = [int][math]::Round($Height / $Dpi * 25.4)
    $size = "$widthMm × $heightMm мм"

    $short = [math]::Min($widthMm, $heightMm)
    $long = [math]::Max($widthMm, $heightMm)
    $formats = [ordered]@{ 'А0' = @(841, 1189); 'А1' = @(594, 841); 'А2' = @(420, 594); 'А3' = @(297, 420); 'А4' = @(210, 297); 'А5' = @(148, 210) }
    foreach ($name in $formats.Keys) {
        $f = $formats[$name]
        if ([math]::Abs($short - $f[0]) -le $f[0] * 0.05 -and [math]::Abs($long - $f[1]) -le $f[1] * 0.05) {
            return "$name · $size"
        }
    }
    return $size
}

# Страницы после первой в порядке номеров (-2 раньше -10) вместе с их превью.
# В старых JSON страницы записаны в порядке строк, а одна страница — строкой, а не массивом
function Get-SortedPages {
    param ([PSCustomObject]$FileData)

    $pages = @(if ($FileData.PSObject.Properties['PngFilePages']) { @($FileData.PngFilePages) | Where-Object { $_ } })
    $previews = @(if ($FileData.PSObject.Properties['PngFilePagesPreview']) { @($FileData.PngFilePagesPreview) })
    $hasPreviews = $previews.Count -eq $pages.Count

    $items = for ($i = 0; $i -lt $pages.Count; $i++) {
        [PSCustomObject]@{
            Png     = [string]$pages[$i]
            Preview = if ($hasPreviews) { [string]$previews[$i] } else { $null }
            Key     = Get-DrawingSortKey $pages[$i]
        }
    }
    return , @($items | Sort-Object { $_.Key })
}

# Строка TOML с массивом строк (массив JSON — допустимый массив TOML)
function Format-TomlArray([string]$Name, [string[]]$Values) {
    return "$Name = " + (ConvertTo-Json -InputObject ([string[]]@($Values)) -Compress) + "`n"
}

function New-RootIndexPage {
    param (
        [string]$OutputPath
    )

    $content = @"
+++
sort_by = "title"
template = "index.html"
+++
"@

    $content | Out-File -FilePath (Join-Path $OutputPath "_index.md") -Encoding utf8
}

function New-SectionPage {
    param (
        [string]$Directory,
        [string]$OriginalName,
        [string]$OutputPath
    )

    $sectionPath = Join-Path $OutputPath $Directory
    New-Item -ItemType Directory -Path $sectionPath -Force | Out-Null

    $content = @"
+++
title = "$OriginalName"
sort_by = "weight"
template = "section.html"
page_template = "page.html"
in_search_index = true

[extra]
directory_name = "$Directory"
+++
"@

    $content | Out-File -FilePath (Join-Path $sectionPath "_index.md") -Encoding utf8
}

function New-ContentPage {
    param (
        [string]$Directory,
        [string]$FileId,
        [PSCustomObject]$FileData,
        [string]$OutputPath,
        # Место листа в папке. Сортировать по названию нельзя: в нём больше нет номера
        [int]$Weight = 0
    )

    $pagePath = Join-Path $OutputPath $Directory
    New-Item -ItemType Directory -Path $pagePath -Force | Out-Null

    $title = ConvertTo-DrawingTitle $FileData.OriginalName
    $sheetNumber = Get-DrawingNumber $FileData.OriginalName
    $weightLine = if ($Weight -gt 0) { "weight = $Weight`n" } else { "" }
    $tags = $FileData.Tags
    $year = $FileData.Year
    $tifFile = $FileData.ResultFileName
    $pngFile = $FileData.PngFile
    $thumbnail = if ($FileData.Thumbnails.PSObject.Properties['400']) { $FileData.Thumbnails.'400' } else { $null }

    # Create front matter
    $frontMatter = @"
+++
title = "$title"
draft = false
file_id = "$FileId"
$weightLine
[extra]
directory_name = "$Directory"

"@

    if ($sheetNumber) {
        $frontMatter += @"
sheet_no = "$sheetNumber"

"@
    }

    if ($year) {
        $frontMatter += @"
scan_year = "$year"

"@
    }

    if ($tifFile) {
        $frontMatter += @"
tif_file = "$tifFile"

"@
    }
    
    if ($pngFile) {
        $frontMatter += @"
png_file = "$pngFile"

"@
    }

    if ($thumbnail) {
        $frontMatter += @"
thumbnail = "$thumbnail"

"@
    }

    # Превью 2000 px для просмотрщика; полный PNG догружается при увеличении
    $preview = if ($FileData.Thumbnails -and $FileData.Thumbnails.PSObject.Properties['2000']) { $FileData.Thumbnails.'2000' } else { $null }
    if ($preview) {
        $frontMatter += "preview = `"$preview`"`n"
    }

    # Остальные страницы многостраничного чертежа, по порядку номеров
    $pages = Get-SortedPages $FileData
    if ($pages.Count -gt 0) {
        $frontMatter += "multi_page = true`n"
        $frontMatter += Format-TomlArray 'png_file_pages' ($pages | ForEach-Object { $_.Png })
        if ($pages[0].Preview) {
            $frontMatter += Format-TomlArray 'png_file_pages_preview' ($pages | ForEach-Object { $_.Preview })
        }
    }

    # Учётные данные скана из TIF и вес файлов
    $scan = if ($FileData.PSObject.Properties['ScanInfo']) { $FileData.ScanInfo } else { $null }
    $pageCount = if ($scan -and $scan.PageCount) { [int]$scan.PageCount } else { 1 + $pages.Count }
    $frontMatter += "page_count = $pageCount`n"
    if ($scan) {
        if ($scan.Dpi) {
            $frontMatter += "scan_dpi = `"$($scan.Dpi) dpi`"`n"
        }
        $scanSize = Format-PixelSize $scan.WidthPx $scan.HeightPx
        if ($scanSize) {
            $frontMatter += "scan_size = `"$scanSize`"`n"
        }
        $sheetSize = Format-SheetSize $scan.WidthPx $scan.HeightPx $scan.Dpi
        if ($sheetSize) {
            $frontMatter += "source_size = `"$sheetSize`"`n"
        }
    }

    $sizes = if ($FileData.PSObject.Properties['FileSizes']) { $FileData.FileSizes } else { $null }
    if ($sizes) {
        $pngSize = Format-FileSize $sizes.Png
        if ($pngSize) {
            $frontMatter += "png_size = `"$pngSize`"`n"
        }
        $tifSize = Format-FileSize $sizes.Tif
        if ($tifSize) {
            $frontMatter += "file_size = `"$tifSize`"`n"
        }
    }

    # Таксономии: теги из имени файла и основной раздел (MainCategory)
    $taxonomyLines = @()

    if ($tags) {
        # Ensure $tags is always treated as an array for consistent JSON output
        $tagsArray = @($tags)
        if ($tagsArray.Count -gt 0) {
            # Force array output even for single elements by using -AsArray parameter
            $tagsJson = $tagsArray | ConvertTo-Json -Compress -AsArray
            $taxonomyLines += "tags = $tagsJson"
        }
    }

    $mainCategory = if ($FileData.PSObject.Properties['MainCategory']) { $FileData.MainCategory } else { $null }
    if (-not [string]::IsNullOrWhiteSpace($mainCategory)) {
        # ConvertTo-Json экранирует кавычки; строка JSON — допустимая строка TOML
        $categoryJson = @($mainCategory.Trim()) | ConvertTo-Json -Compress -AsArray
        $taxonomyLines += "razdely = $categoryJson"
    }

    if ($taxonomyLines.Count -gt 0) {
        $frontMatter += @"

[taxonomies]
$($taxonomyLines -join "`n")

"@
    }

    $frontMatter += @"

+++
"@

    $frontMatter | Out-File -FilePath (Join-Path $pagePath "$FileId.md") -Encoding utf8
}

function Format-JsonFileIntoContent {
    param (
        [string]$JsonPath,
        [string]$OutputPath
    )

    $jsonContent = Get-Content $JsonPath -Raw -Encoding utf8 | ConvertFrom-Json
    $directory = $jsonContent.Directory
    $originalName = $jsonContent.OriginalName

    # Create section
    New-SectionPage -Directory $directory -OutputPath $OutputPath -OriginalName $originalName

    # Create pages for each file, numbered in sheet order
    $sortedFiles = [System.Collections.Generic.SortedDictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($file in $jsonContent.Files.PSObject.Properties) {
        $sortedFiles["$(Get-DrawingSortKey $file.Value.OriginalName)`0$($file.Name)"] = $file
    }

    $weight = 0
    foreach ($file in $sortedFiles.Values) {
        $weight++
        New-ContentPage -Directory $directory -FileId $file.Name -FileData $file.Value -OutputPath $OutputPath -Weight $weight
    }
}

Export-ModuleMember -Function New-RootIndexPage, New-SectionPage, New-ContentPage, Format-JsonFileIntoContent,
    ConvertTo-DrawingTitle, Get-DrawingNumber, Get-DrawingSortKey,
    Format-FileSize, Format-PixelSize, Format-SheetSize, Get-SortedPages