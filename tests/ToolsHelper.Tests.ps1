BeforeAll {
    Import-Module $PSScriptRoot/../libs/ToolsHelper.psm1 -Force
}

Describe "Get-ToolCommand -Tool Vips" {
    It "Returns vips when vipsthumbnail and vipsheader are installed" {
        Mock -ModuleName ToolsHelper Test-CommandExists { $true }
        Get-ToolCommand -Tool Vips | Should -Be 'vips'
    }

    It "Fails when one of the vips commands is missing" {
        Mock -ModuleName ToolsHelper Test-CommandExists { $command -ne 'vipsheader' }
        { Get-ToolCommand -Tool Vips } | Should -Throw "*vips*"
    }
}

Describe "Get-PreviewImageTool" {
    It "Prefers vips when both tools are installed" {
        Mock -ModuleName ToolsHelper Test-CommandExists { $true }
        Mock -ModuleName ToolsHelper Get-Command { [PSCustomObject]@{ Name = $Name } } -ParameterFilter { $Name -eq 'magick' }
        Get-PreviewImageTool | Should -Be 'vips'
    }

    It "Falls back to ImageMagick 7 without vips" {
        Mock -ModuleName ToolsHelper Test-CommandExists { $false }
        Mock -ModuleName ToolsHelper Get-Command { [PSCustomObject]@{ Name = 'magick' } } -ParameterFilter { $Name -eq 'magick' }
        Get-PreviewImageTool | Should -Be 'magick'
    }

    It "Returns 'magick' on Windows, where the command is magick.exe" {
        Mock -ModuleName ToolsHelper Test-CommandExists { $false }
        Mock -ModuleName ToolsHelper Get-Command { [PSCustomObject]@{ Name = 'magick.exe' } } -ParameterFilter { $Name -eq 'magick' }
        Get-PreviewImageTool | Should -Be 'magick'
    }

    It "Fails when neither vips nor ImageMagick 7 is installed" {
        Mock -ModuleName ToolsHelper Test-CommandExists { $false }
        Mock -ModuleName ToolsHelper Get-Command { throw "not found" } -ParameterFilter { $Name -eq 'magick' }
        { Get-PreviewImageTool } | Should -Throw "*vips*ImageMagick*"
    }
}
