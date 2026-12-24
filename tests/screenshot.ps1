# capture the full screen to a PNG
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$b = [System.Windows.Forms.SystemInformation]::VirtualScreen
$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
$g.Dispose()
$bmp.Save('W:\study\sandbox\powershell\ite\tests\screen.png', [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
"saved"
