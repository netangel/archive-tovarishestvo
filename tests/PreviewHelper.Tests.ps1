BeforeAll {
    Import-Module $PSScriptRoot/../libs/PreviewHelper.psm1 -Force

    # Папка чертежей с пустыми файлами-заглушками
    function New-TestFolder {
        param ([string[]]$Files, [string]$ThumbnailsName = 'Thumbnails')
        $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $dir $ThumbnailsName) -Force | Out-Null
        foreach ($file in $Files) {
            Set-Content -LiteralPath (Join-Path $dir $file) -Value ('x' * 10) -NoNewline
        }
        return $dir
    }
}

Describe "Get-PreviewFileName" {
    It "Turns '<Png>' into '<Preview>'" -ForEach @(
        @{ Png = "a.png"; Preview = "a_2000.webp" }
        @{ Png = "1059_MRT_Vedomost_1950-3.png"; Preview = "1059_MRT_Vedomost_1950-3_2000.webp" }
    ) {
        Get-PreviewFileName $Png | Should -Be $Preview
    }
}

Describe "Get-ThumbnailsPath" {
    It "Uses the existing folder whatever its letter case" {
        $dir = New-TestFolder -ThumbnailsName 'thumbnails'
        Split-Path (Get-ThumbnailsPath -DirectoryPath $dir) -Leaf | Should -BeExactly 'thumbnails'
    }

    It "Creates Thumbnails when asked and none exists" {
        $dir = Join-Path $TestDrive 'no-thumbs'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $path = Get-ThumbnailsPath -DirectoryPath $dir -Create
        Split-Path $path -Leaf | Should -BeExactly 'Thumbnails'
        Test-Path $path | Should -BeTrue
    }
}

Describe "Get-PngFilePages" {
    It "Turns a single page stored as a string into an array" {
        $pages = Get-PngFilePages ([PSCustomObject]@{ PngFilePages = "a-1.png" })
        , $pages | Should -BeOfType [array]
        $pages.Count | Should -Be 1
    }

    It "Returns an empty array when there are no pages" {
        (Get-PngFilePages ([PSCustomObject]@{ PngFile = "a.png" })).Count | Should -Be 0
        (Get-PngFilePages ([PSCustomObject]@{ PngFilePages = @() })).Count | Should -Be 0
    }
}

Describe "Get-MissingPreviews" {
    It "Lists every page whose preview is missing and skips missing PNGs" {
        $dir = New-TestFolder -Files @("a-0.png", "a-1.png")
        Set-Content -LiteralPath (Join-Path $dir "Thumbnails/a-1_2000.webp") -Value 'x'
        $fileData = [PSCustomObject]@{ PngFile = "a-0.png"; PngFilePages = @("a-1.png", "a-2.png") }

        $jobs = @(Get-MissingPreviews -FileData $fileData -DirectoryPath $dir)

        $jobs.Count | Should -Be 1
        Split-Path $jobs[0].Input -Leaf | Should -Be "a-0.png"
        Split-Path $jobs[0].Output -Leaf | Should -Be "a-0_2000.webp"
    }

    It "Lists existing previews again with -Force" {
        $dir = New-TestFolder -Files @("a.png")
        Set-Content -LiteralPath (Join-Path $dir "Thumbnails/a_2000.webp") -Value 'x'
        @(Get-MissingPreviews -FileData ([PSCustomObject]@{ PngFile = "a.png" }) -DirectoryPath $dir -Force).Count | Should -Be 1
    }
}

Describe "Update-ArchiveFileData" {
    BeforeAll {
        Mock -ModuleName PreviewHelper Get-ScanInfo {
            [PSCustomObject][ordered]@{ WidthPx = 2475; HeightPx = 1804; Dpi = 300; PageCount = 3 }
        }
    }

    It "Adds previews, scan data and file sizes for a multi-page drawing" {
        $dir = New-TestFolder -Files @("a.tif", "a-0.png", "a-1.png", "a-2.png")
        "a-0", "a-1", "a-2" | ForEach-Object { Set-Content -LiteralPath (Join-Path $dir "Thumbnails/${_}_2000.webp") -Value 'x' }
        $fileData = [PSCustomObject]@{
            ResultFileName = "a.tif"
            PngFile        = "a-0.png"
            MultiPage      = $true
            Thumbnails     = [PSCustomObject]@{ "400" = "a-0.png" }
            PngFilePages   = @("a-1.png", "a-2.png")
        }

        $result = Update-ArchiveFileData -FileData $fileData -DirectoryPath $dir -Tool 'vips'

        $result.Changed | Should -BeTrue
        $result.Problems | Should -BeNullOrEmpty
        $fileData.Thumbnails.'2000' | Should -Be "a-0_2000.webp"
        $fileData.PngFilePagesPreview | Should -Be @("a-1_2000.webp", "a-2_2000.webp")
        $fileData.ScanInfo.Dpi | Should -Be 300
        $fileData.FileSizes.Tif | Should -Be 10
        $fileData.FileSizes.Png | Should -Be 10
    }

    It "Keeps a one-page preview list as a JSON array" {
        $dir = New-TestFolder -Files @("b.tif", "b-0.png", "b-1.png")
        "b-0", "b-1" | ForEach-Object { Set-Content -LiteralPath (Join-Path $dir "Thumbnails/${_}_2000.webp") -Value 'x' }
        $fileData = [PSCustomObject]@{ ResultFileName = "b.tif"; PngFile = "b-0.png"; Thumbnails = [PSCustomObject]@{}; PngFilePages = "b-1.png" }

        $null = Update-ArchiveFileData -FileData $fileData -DirectoryPath $dir -Tool 'vips'

        ($fileData | ConvertTo-Json -Depth 5 -Compress) | Should -Match ([regex]::Escape('"PngFilePagesPreview":["b-1_2000.webp"]'))
    }

    It "Leaves out a preview that is not on disk" {
        $dir = New-TestFolder -Files @("c.tif", "c.png")
        $fileData = [PSCustomObject]@{ ResultFileName = "c.tif"; PngFile = "c.png"; Thumbnails = [PSCustomObject]@{ "400" = "c.png" } }

        $null = Update-ArchiveFileData -FileData $fileData -DirectoryPath $dir -Tool 'vips'

        $fileData.Thumbnails.PSObject.Properties['2000'] | Should -BeNullOrEmpty
    }

    It "Reports missing files and a page count that does not match" {
        $dir = New-TestFolder -Files @("d.tif")
        $fileData = [PSCustomObject]@{ ResultFileName = "d.tif"; PngFile = "d.png"; Thumbnails = [PSCustomObject]@{} }

        $result = Update-ArchiveFileData -FileData $fileData -DirectoryPath $dir -Tool 'vips'

        $result.Problems | Should -Contain "нет PNG: d.png"
        $result.Problems | Should -Contain "страниц в TIF: 3, PNG: 1"
        $fileData.FileSizes.PSObject.Properties.Name | Should -Be @("Tif")
    }

    It "Reports no change on a second run" {
        $dir = New-TestFolder -Files @("e.tif", "e.png")
        $fileData = [PSCustomObject]@{ ResultFileName = "e.tif"; PngFile = "e.png"; Thumbnails = [PSCustomObject]@{} }
        $null = Update-ArchiveFileData -FileData $fileData -DirectoryPath $dir -Tool 'vips'

        (Update-ArchiveFileData -FileData $fileData -DirectoryPath $dir -Tool 'vips').Changed | Should -BeFalse
    }
}

Describe "Real image tools" {
    BeforeDiscovery {
        Import-Module $PSScriptRoot/../libs/ToolsHelper.psm1 -Force
        # Проверяем каждый установленный инструмент, а не только выбранный по умолчанию
        $script:tools = @(
            if (Test-Vips) { 'vips' }
            if (Test-ImageMagick) { 'magick' }
        )
    }

    It "Makes a WebP preview no wider than 2000 px and reads TIF facts with <_>" -ForEach $script:tools {
        $tool = $_
        $dir = Join-Path $TestDrive "real-$tool"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $png = Join-Path $dir 'big.png'
        $tif = Join-Path $dir 'big.tif'
        if ($tool -eq 'vips') {
            & vips black $png 3000 1500
            & vips black "$dir/plain.tif" 3000 1500
            & vips copy "$dir/plain.tif" $tif --xres 11.811 --yres 11.811
        }
        else {
            & magick -size 3000x1500 xc:white $png
            & magick -size 3000x1500 xc:white -units PixelsPerInch -density 300 $tif
        }

        $out = Join-Path $dir 'big_2000.webp'
        New-PreviewImage -InputPath $png -OutputPath $out -Tool $tool
        Test-Path $out | Should -BeTrue

        $info = Get-ScanInfo -TifPath $tif -Tool $tool
        $info.WidthPx | Should -Be 3000
        $info.HeightPx | Should -Be 1500
        $info.Dpi | Should -Be 300
        $info.PageCount | Should -Be 1

        (Get-ScanInfo -TifPath $out -Tool $tool).WidthPx | Should -Be 2000
    }

    It "Refuses ImageMagick 6 and other tools" {
        { New-PreviewImage -InputPath 'a.png' -OutputPath 'a.webp' -Tool 'convert' } | Should -Throw
    }
}
