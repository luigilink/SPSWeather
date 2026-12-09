function Get-SPSVersionBaselineSection {
    <#
        .SYNOPSIS
        Spreads the rows of the version baseline over the sections of the report, one section for each product.

        .DESCRIPTION
        Get-SPSVersionBaselineStatus gives the rows of all the products, each with its product. The report has one section for each product
        (Windows Server, SharePoint Server, .NET Framework, Workflow Manager client) and one for what is not about a product (the baseline
        file, the list of the servers): a product with its own table in the Versions & support card, with its OK or its alert. A row of a
        product that has no section goes to the last one, so that no row is ever lost.

        Returns an ordered table that has every section, in the order of the card, each with its rows (an empty list when it has none).

        .PARAMETER Row
        The rows of Get-SPSVersionBaselineStatus, for one farm or for all.

        .EXAMPLE
        $versionSections = Get-SPSVersionBaselineSection -Row $tbVersionBaselineStatus
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param
    (
        [Parameter()]
        [AllowNull()]
        $Row
    )

    $products = @(Get-SPSVersionBaselineProduct)
    $sections = [ordered]@{}
    foreach ($product in $products) { $sections[$product.Section] = New-Object -TypeName System.Collections.ArrayList }
    $fallback = $products[$products.Count - 1].Section

    foreach ($item in @($Row | Where-Object -FilterScript { $null -ne $_ })) {
        $name = if ($null -ne $item.PSObject.Properties['Product']) { "$($item.Product)" } else { '' }
        $product = @($products | Where-Object -FilterScript { $_.Name -eq $name })[0]
        $target = if ($null -ne $product) { $product.Section } else { $fallback }
        [void]$sections[$target].Add($item)
    }

    $result = [ordered]@{}
    foreach ($key in $sections.Keys) { $result[$key] = @($sections[$key]) }
    return $result
}
