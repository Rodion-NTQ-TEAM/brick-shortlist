#requires -Version 7.0
param(
    [Parameter(Mandatory)][string]$Wanted,
    [Parameter(Mandatory)][string]$Stock,
    [Parameter(Mandatory)][string]$OutputFile,
    [ValidateSet('QTY','MINQTY')][string]$StockQuantityField = 'QTY'
)
$ErrorActionPreference = 'Stop'
function Read-Inventory([string]$File) {
    $doc = [Xml.XmlDocument]::new()
    $reader = [Xml.XmlReader]::Create((Get-Item -LiteralPath $File).FullName)
    try { $doc.Load($reader) } finally { $reader.Dispose() }
    if (!$doc.SelectSingleNode('/INVENTORY') -or $doc.SelectSingleNode('/INVENTORY/*[not(self::ITEM)]')) {
        throw "Expected an INVENTORY containing ITEM elements in $File"
    }
    return ,$doc
}
function Get-Count([string]$Value, [string]$Field) {
    if ($Value -notmatch '^[0-9]+$') { throw "Expected a non-negative integer in $Field" }
    return [long]$Value
}
function Get-PartKey($Item) {
    $color = [string]$Item.COLOR
    if ($Item.ITEMTYPE -eq 'M') { $color = '' }
    elseif ($color -and $color -notmatch '^[0-9]+$') { throw "Invalid COLOR for $($Item.ITEMID)" }
    if (!$Item.ITEMTYPE -or !$Item.ITEMID) {
        throw 'Each lot needs ITEMTYPE and ITEMID.'
    }
    return ConvertTo-Json -Compress -InputObject @([string]$Item.ITEMTYPE,[string]$Item.ITEMID,$color)
}
try {
    $doc = Read-Inventory $Wanted
    $owned = Read-Inventory $Stock
    $pool = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($lot in $owned.SelectNodes('/INVENTORY/ITEM')) {
        $key = Get-PartKey $lot
        $condition = [string]$lot.CONDITION
        if ($condition -notin 'N','U','') { throw "Unknown stock condition $condition" }
        if (!$pool.ContainsKey($key)) { $pool[$key] = @{} }
        $pool[$key][$condition] += Get-Count $lot.$StockQuantityField "stock $StockQuantityField"
    }
    $filled = 0L
    $missing = 0L
    # Allocate condition-specific lots first. Keep original XML order for export.
    $lots = $doc.SelectNodes('/INVENTORY/ITEM') | Sort-Object -Stable { [string]$_.CONDITION -notin 'N','U' }
    foreach ($lot in $lots) {
        $key = Get-PartKey $lot
        $needed = Get-Count $lot.MINQTY 'wanted MINQTY'
        if ($lot.SelectSingleNode('QTYFILLED')) {
            $needed = [Math]::Max(0L, $needed - (Get-Count $lot.QTYFILLED QTYFILLED))
            $null = $lot.RemoveChild($lot.SelectSingleNode('QTYFILLED'))
        }
        $condition = [string]$lot.CONDITION
        if ($condition -notin 'N','U','X','') { throw "Unknown wanted condition $condition" }
        $eligible = if ($condition -in 'N','U') { $condition } else { '', 'U', 'N' }
        foreach ($kind in $eligible) {
            if (!$pool.ContainsKey($key)) { break }
            $used = [Math]::Min($needed, [long]$pool[$key][$kind])
            $pool[$key][$kind] -= $used
            $filled += $used
            $needed -= $used
        }
        if ($needed) { $lot.MINQTY = [string]$needed; $missing += $needed }
        else { $null = $lot.ParentNode.RemoveChild($lot) }
    }
    $stream = [IO.File]::Open($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile), 'CreateNew', 'Write','None')
    try { $doc.Save($stream) } finally { $stream.Dispose() }
    [ordered]@{allocatedFromStock=$filled; stillNeeded=$missing; lots=$doc.SelectNodes('/INVENTORY/ITEM').Count} | ConvertTo-Json
} catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }
