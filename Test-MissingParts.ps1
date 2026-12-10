#requires -Version 7.0
$ErrorActionPreference='Stop'
$dir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$null = [IO.Directory]::CreateDirectory($dir)
Push-Location $dir
try {
    $item = '<ITEM><ITEMTYPE>P</ITEMTYPE><ITEMID>3001</ITEMID><COLOR>4</COLOR>'
    Set-Content wanted.xml "<INVENTORY>${item}<MINQTY>5</MINQTY><QTYFILLED>1</QTYFILLED><REMARKS>Keep</REMARKS></ITEM>${item}<CONDITION>N</CONDITION><MINQTY>3</MINQTY></ITEM></INVENTORY>"
    Set-Content stock.xml "<INVENTORY>${item}<CONDITION>N</CONDITION><QTY>3</QTY></ITEM>${item}<CONDITION>U</CONDITION><QTY>2</QTY></ITEM></INVENTORY>"
    $command = Join-Path $PSScriptRoot 'Get-MissingParts.ps1'
    $params = '-Wanted','wanted.xml','-Stock','stock.xml','-OutputFile','result.xml'
    $result = pwsh -NoProfile -File $command @params | ConvertFrom-Json
    if ($LASTEXITCODE -or $result.stillNeeded -ne 2 -or $result.allocatedFromStock -ne 5) { throw 'Incorrect stock allocation' }
    $xml = [xml](Get-Content result.xml -Raw)
    if ($xml.INVENTORY.ITEM.MINQTY -ne '2' -or $xml.INVENTORY.ITEM.REMARKS -ne 'Keep' -or $xml.INVENTORY.ITEM.QTYFILLED) { throw 'Incorrect exported lot' }
    $null = pwsh -NoProfile -File $command @params 2>$null
    if ($LASTEXITCODE -ne 1) { throw 'Overwrite accepted' }
    [IO.File]::Delete((Join-Path $dir 'result.xml'))
    $converted = (Get-Content stock.xml -Raw).Replace('<QTY>','<MINQTY>').Replace('</QTY>','</MINQTY>')
    Set-Content stock.xml $converted
    $result = pwsh -NoProfile -File $command @params -StockQuantityField MINQTY | ConvertFrom-Json
    if ($LASTEXITCODE -or $result.stillNeeded -ne 2) { throw 'MINQTY stock allocation failed' }
    'Passed allocation, quantity, metadata and overwrite checks.'
} finally {
    Pop-Location
    foreach ($name in 'wanted.xml','stock.xml','result.xml') { [IO.File]::Delete((Join-Path $dir $name)) }
    [IO.Directory]::Delete($dir)
}
