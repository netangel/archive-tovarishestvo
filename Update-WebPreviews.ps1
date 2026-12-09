#Requires -Version 7.0
<#
.SYNOPSIS
    Делает превью 2000 px для просмотрщика и записывает учётные данные сканов в метаданные.

.DESCRIPTION
    Отдельный шаг для уже обработанного архива. Для каждого чертежа в JSON метаданных:

    1. Делает превью <имя png>_2000.webp в папке Thumbnails для PNG первой страницы
       и для всех остальных страниц. Уже готовые превью не переделывает (кроме -Force).
    2. Записывает в JSON:
         Thumbnails."2000"    — превью первой страницы
         PngFilePagesPreview  — превью остальных страниц, в порядке PngFilePages
         ScanInfo             — { WidthPx, HeightPx, Dpi, PageCount } из TIF
         FileSizes            — { Tif, Png } в байтах
    Ссылка на превью попадает в JSON, только если файл превью есть на диске.

    Повторный запуск безопасен: JSON перезаписывается, только если что-то изменилось.
    Работает на Windows (NAS через сетевую папку) и на Linux. Нужен vips (предпочтительно)
    или ImageMagick 7.

.PARAMETER ArchivePath
    Папка обработанного архива: в ней папки чертежей (<Directory>/*.tif, *.png, Thumbnails/).

.PARAMETER MetadataPath
    Папка с JSON метаданных (репозиторий metadata).

.PARAMETER Directory
    Обработать только эти папки (имя JSON без .json). По умолчанию — все.

.PARAMETER ReportPath
    CSV со списком проблем: нет TIF или PNG, не совпадает число страниц.

.EXAMPLE
    ./Update-WebPreviews.ps1 -ArchivePath '\\pomor_schooner\drawings\public\archive' -MetadataPath ../metadata

.EXAMPLE
    ./Update-WebPreviews.ps1 -ArchivePath ./media -MetadataPath ../metadata -Directory 01-70 -SkipImages
#>
[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [string]$ArchivePath,

    [Parameter(Mandatory)]
    [string]$MetadataPath,

    [string[]]$Directory,

    # Переделать превью, даже если они уже есть
    [switch]$Force,

    # Не делать превью, только обновить метаданные
    [switch]$SkipImages,

    # Сколько превью делать одновременно
    [int]$ThrottleLimit = 2,

    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$modulePath = Join-Path $PSScriptRoot 'libs/PreviewHelper.psm1'
Import-Module $modulePath -Force

foreach ($path in @($ArchivePath, $MetadataPath)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Папка не найдена: $path"
    }
}

$tool = Get-PreviewImageTool
Write-Host "Инструмент: $tool"

$jsonFiles = Get-ChildItem -LiteralPath $MetadataPath -Filter '*.json' -File | Sort-Object Name
if ($Directory) {
    $jsonFiles = $jsonFiles | Where-Object { $Directory -contains $_.BaseName }
}

$problems = [System.Collections.Generic.List[object]]::new()
$stats = [ordered]@{ Folders = 0; Files = 0; PreviewsMade = 0; PreviewsFailed = 0; JsonChanged = 0 }

foreach ($jsonFile in $jsonFiles) {
    $raw = Get-Content -LiteralPath $jsonFile.FullName -Raw -Encoding utf8
    $metadata = $raw | ConvertFrom-Json
    $dirPath = Join-Path $ArchivePath $metadata.Directory

    if (-not (Test-Path -LiteralPath $dirPath)) {
        Write-Warning "Папка чертежей не найдена: $dirPath"
        $problems.Add([PSCustomObject]@{ Directory = $metadata.Directory; File = ''; Problem = 'нет папки чертежей' })
        continue
    }

    $stats.Folders++
    $files = @($metadata.Files.PSObject.Properties)
    Write-Host "$($metadata.Directory): чертежей $($files.Count)"

    # 1. Превью
    if (-not $SkipImages) {
        $null = Get-ThumbnailsPath -DirectoryPath $dirPath -Create
        # Один PNG может встречаться в двух чертежах: делаем его превью один раз
        $jobs = @($files | ForEach-Object { Get-MissingPreviews -FileData $_.Value -DirectoryPath $dirPath -Force:$Force } |
            Group-Object Output | ForEach-Object { $_.Group[0] })
        if ($jobs.Count -gt 0) {
            Write-Host "  превью: $($jobs.Count)"
            $results = $jobs | ForEach-Object -ThrottleLimit $ThrottleLimit -Parallel {
                Import-Module $using:modulePath
                $job = $_
                try {
                    New-PreviewImage -InputPath $job.Input -OutputPath $job.Output -Tool $using:tool
                    [PSCustomObject]@{ Ok = $true; Input = $job.Input; Error = $null }
                }
                catch {
                    [PSCustomObject]@{ Ok = $false; Input = $job.Input; Error = "$_" }
                }
            }
            foreach ($result in $results) {
                if ($result.Ok) {
                    $stats.PreviewsMade++
                }
                else {
                    $stats.PreviewsFailed++
                    Write-Warning $result.Error
                    $problems.Add([PSCustomObject]@{ Directory = $metadata.Directory; File = (Split-Path $result.Input -Leaf); Problem = 'превью не получилось' })
                }
            }
        }
    }

    # 2. Метаданные
    foreach ($file in $files) {
        $stats.Files++
        $result = Update-ArchiveFileData -FileData $file.Value -DirectoryPath $dirPath -Tool $tool
        foreach ($problem in $result.Problems) {
            $problems.Add([PSCustomObject]@{ Directory = $metadata.Directory; File = $file.Value.OriginalName; Problem = $problem })
        }
    }

    $json = $metadata | ConvertTo-Json -Depth 10
    if ($json -cne $raw.TrimEnd()) {
        $json | Set-Content -LiteralPath $jsonFile.FullName -Encoding utf8
        $stats.JsonChanged++
    }
}

Write-Host ""
Write-Host ("Папок: {0}, чертежей: {1}, превью сделано: {2}, ошибок превью: {3}, JSON изменено: {4}" -f
    $stats.Folders, $stats.Files, $stats.PreviewsMade, $stats.PreviewsFailed, $stats.JsonChanged)

if ($problems.Count -gt 0) {
    Write-Host "Проблем: $($problems.Count)"
    $problems | Group-Object { $_.Problem -replace ':.*$', '' } | Sort-Object Count -Descending | ForEach-Object {
        Write-Host ("{0,6}  {1}" -f $_.Count, $_.Name)
    }
    if ($ReportPath) {
        $problems | Export-Csv -LiteralPath $ReportPath -Encoding utf8BOM
        Write-Host "Отчёт: $ReportPath"
    }
}
