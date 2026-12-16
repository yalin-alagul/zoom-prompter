$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot/.."
$target = 'build/windows/ZoomPrompter'
$archive = 'build/ZoomPrompter-0.2.0-Windows-x64.zip'
$model = 'vosk-model-small-en-us-0.15'
$checksum = '30f26242c4eb449f948e42cb302dd7a686cb29a3423a8367f99ff41780942498'
if (Test-Path $target) { Remove-Item -Recurse -Force $target }
dotnet publish Windows/ZoomPrompter.csproj -c Release -r win-x64 --self-contained true -o $target -p:DebugType=None
if ($LASTEXITCODE) { throw 'Publish failed' }
if (!(Test-Path build/model.zip)) {
    curl.exe --fail --location --retry 4 "https://alphacephei.com/vosk/models/$model.zip" -o build/model.zip
    if ($LASTEXITCODE) { throw 'Speech model download failed' }
}
if ((Get-FileHash build/model.zip).Hash -ne $checksum) { throw 'Speech model checksum mismatch' }
Expand-Archive build/model.zip -DestinationPath $target
Copy-Item Windows/*.txt $target
$process = Start-Process "$target/ZoomPrompter.exe" -ArgumentList '--self-test' -PassThru
if (!$process.WaitForExit(90000)) { $process.Kill(); throw 'Self-test timed out' }
Get-Content "$target/self-test.log"
if ($process.ExitCode) { throw 'Self-test failed' }
Remove-Item "$target/self-test.log"
Compress-Archive $target $archive -Force
"$((Get-FileHash $archive).Hash.ToLower())  $(Split-Path $archive -Leaf)" | Set-Content "$archive.sha256" -Encoding ascii
