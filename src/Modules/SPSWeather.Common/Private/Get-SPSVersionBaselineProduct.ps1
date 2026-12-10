function Get-SPSVersionBaselineProduct {
    <#
        .SYNOPSIS
        Lists the products that the version baseline judges, with the section of the report that holds the rows of each.

        .DESCRIPTION
        The only place that ties a product of the version baseline to its section of the report: the judge takes the display name of a
        product from it, and Get-SPSVersionBaselineSection spreads the rows over the sections with it. Each product has its own section, so
        that the Versions & support card of the dashboard says at a glance which product is fine and which is not, with a table for each.
        Adding a product that SPSWeather judges by itself (SQL Server) is an entry here, its section in the report (the area, the email, the
        identity of its rows, the title in each language) and the code that reads and judges it. An application is not: a site declares it in
        the list Products of the baseline file, and its rows go to the one section Applications, whatever their number. A declared application
        never takes the key or the name of an entry here.

        Returns Key (the name used in the baseline file and in the code), Name (the text of the Product column) and Section (the section of
        the report). The product Applications stands for the applications of the baseline file: its section holds the rows of each of them,
        which tell them apart by the Product column. The product Versions is what is not about one product: the baseline file, the list of the
        servers, a server that could not be reached.

        .EXAMPLE
        Get-SPSVersionBaselineProduct
    #>
    [CmdletBinding()]
    [OutputType([System.Object[]])]
    param ()

    return @(
        [PSCustomObject]@{ Key = 'WindowsServer'; Name = 'Windows Server'; Section = 'VersionWindowsServerStatus' }
        [PSCustomObject]@{ Key = 'SharePointServer'; Name = 'SharePoint Server'; Section = 'VersionSharePointServerStatus' }
        [PSCustomObject]@{ Key = 'DotNetFramework'; Name = '.NET Framework'; Section = 'VersionDotNetFrameworkStatus' }
        [PSCustomObject]@{ Key = 'WorkflowManagerClient'; Name = 'Workflow Manager client'; Section = 'VersionWorkflowManagerStatus' }
        [PSCustomObject]@{ Key = 'SqlServer'; Name = 'SQL Server'; Section = 'VersionSqlServerStatus' }
        [PSCustomObject]@{ Key = 'Applications'; Name = 'Applications'; Section = 'VersionApplicationStatus' }
        [PSCustomObject]@{ Key = 'Versions'; Name = 'Versions'; Section = 'VersionBaselineStatus' }
    )
}
