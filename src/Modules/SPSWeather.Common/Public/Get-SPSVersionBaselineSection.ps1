function Get-SPSVersionBaselineSection {
    <#
        .SYNOPSIS
        Spreads the rows of the version baseline over the sections of the report, one section for each product.

        .DESCRIPTION
        Get-SPSVersionBaselineStatus gives the rows of all the products, each with its product. The report has one section for each product
        (Windows Server, SharePoint Server, .NET Framework, Workflow Manager client, SQL Server), one for the applications that the baseline
        file declares and one for what is not about a product (the baseline file, the list of the servers): a product with its own table in
        the Versions & support card, with its OK or its alert. The section of the applications holds the rows of every application, whatever
        their number, and the Product column tells them apart: a row whose product is none of the others is about an application. A row with
        no product goes to the last section, so that no row is ever lost.

        Returns an ordered table that has every section, in the order of the card, each with its rows (an empty list when it has none).

        The .NET table of before (Get-SYSDOTNETVersion, one row for each server with its version) is kept for the servers that the .NET Framework section
        says nothing about: when the check is excluded or its CVE check is turned off, when an exception hides what it would say, or when nothing is judged.
        Without it, the version of such a server would be said nowhere. With -DotNetVersion the table has one more entry, SYSDOTNETVersion, after the
        sections of the card, that holds the rows of those servers only.

        .PARAMETER Row
        The rows of Get-SPSVersionBaselineStatus, for one farm or for all.

        .PARAMETER DotNetVersion
        The rows of Get-SYSDOTNETVersion, for one farm or for all.

        .EXAMPLE
        $versionSections = Get-SPSVersionBaselineSection -Row $tbVersionBaselineStatus -DotNetVersion $tbSYSDOTNETVersion
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param
    (
        [Parameter()]
        [AllowNull()]
        $Row,

        [Parameter()]
        [AllowNull()]
        $DotNetVersion
    )

    $products = @(Get-SPSVersionBaselineProduct)
    $sections = [ordered]@{}
    foreach ($product in $products) { $sections[$product.Section] = New-Object -TypeName System.Collections.ArrayList }
    $fallback = $products[$products.Count - 1].Section
    $applicationSection = @($products | Where-Object -FilterScript { $_.Key -eq 'Applications' })[0].Section

    foreach ($item in @($Row | Where-Object -FilterScript { $null -ne $_ })) {
        $name = if ($null -ne $item.PSObject.Properties['Product']) { "$($item.Product)" } else { '' }
        $product = @($products | Where-Object -FilterScript { $_.Name -eq $name })[0]
        # A row with a product that SPSWeather does not judge by itself is about an application of the baseline file; a row with no product is not about one
        $target = if ($null -ne $product) { $product.Section } elseif ($name.Trim().Length -gt 0) { $applicationSection } else { $fallback }
        [void]$sections[$target].Add($item)
    }

    $result = [ordered]@{}
    foreach ($key in $sections.Keys) { $result[$key] = @($sections[$key]) }

    if ($PSBoundParameters.ContainsKey('DotNetVersion')) {
        # A row of the section names one server, or several that it groups with a comma: those are the servers whose version the section says
        $dotNetSection = ($products | Where-Object -FilterScript { $_.Key -eq 'DotNetFramework' }).Section
        $covered = @{}   # a hashtable ignores the case of its keys, and so does the name of a server
        foreach ($item in @($result[$dotNetSection])) {
            $farm = if ($null -ne $item.PSObject.Properties['Farm']) { "$($item.Farm)" } else { '' }
            $names = if ($null -ne $item.PSObject.Properties['Server']) { "$($item.Server)" } else { '' }
            foreach ($name in @($names -split ',')) {
                if ($name.Trim()) { $covered["$farm|$($name.Trim())"] = $true }
            }
        }
        $left = New-Object -TypeName System.Collections.ArrayList
        foreach ($item in @($DotNetVersion | Where-Object -FilterScript { $null -ne $_ })) {
            $farm = if ($null -ne $item.PSObject.Properties['Farm']) { "$($item.Farm)" } else { '' }
            $name = if ($null -ne $item.PSObject.Properties['Server']) { "$($item.Server)".Trim() } else { '' }
            if (-not $covered.ContainsKey("$farm|$name")) { [void]$left.Add($item) }
        }
        $result['SYSDOTNETVersion'] = @($left)
    }
    return $result
}
