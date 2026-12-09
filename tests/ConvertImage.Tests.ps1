BeforeDiscovery {
    $script:hasMagick = [bool](Get-Command magick -ErrorAction SilentlyContinue)
}

BeforeAll {
    Import-Module $PSScriptRoot/../libs/ConvertImage.psm1 -Force
}

Describe "Optimize-Tiff" -Skip:(-not $script:hasMagick) {
    It "Halves the DPI together with the pixels, so the sheet size in mm stays the same" {
        $in = Join-Path $TestDrive 'in.tif'
        $out = Join-Path $TestDrive 'out.tif'
        & magick -size 1000x500 xc:white -units PixelsPerInch -density 600 $in

        Optimize-Tiff -InputTiffFile (Get-Item $in) -OutputTiffFileName $out

        $width, $height, $dpi = (& magick identify -units PixelsPerInch -format '%w %h %x' $out) -split ' '
        [int]$width | Should -Be 500
        [int]$height | Should -Be 250
        [double]$dpi | Should -Be 300
    }

    It "Leaves the DPI alone when the file has none" {
        $in = Join-Path $TestDrive 'nodpi.tif'
        $out = Join-Path $TestDrive 'nodpi-out.tif'
        & magick -size 1000x500 xc:white $in

        { Optimize-Tiff -InputTiffFile (Get-Item $in) -OutputTiffFileName $out } | Should -Not -Throw
        (& magick identify -format '%w' $out) | Should -Be '500'
    }
}
