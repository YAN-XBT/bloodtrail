# Runs the app, optionally moves or clicks in it, and saves pictures of its own window only.
# Steps: "wait 500", "move x y", "click x y", "shot name", "key virtual-code", "size w h", "measure seconds"
param([string]$Exe,[string]$OutDir,[string[]]$Steps,[string]$With="")
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;using System.Runtime.InteropServices;
public class W{[DllImport("user32.dll")]public static extern bool PrintWindow(IntPtr h,IntPtr dc,uint f);
[DllImport("user32.dll")]public static extern bool GetClientRect(IntPtr h,out R r);
[DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out R r);
[DllImport("user32.dll")]public static extern bool SetWindowPos(IntPtr h,IntPtr a,int x,int y,int w,int t,uint f);
[DllImport("user32.dll")]public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")]public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
public struct R{public int L,T,Rt,B;}}
"@
[void][W]::SetProcessDPIAware()
$p=if($With){Start-Process $Exe -ArgumentList $With -PassThru}else{Start-Process $Exe -PassThru}; while(!$p.HasExited -and $p.MainWindowHandle -eq 0){Start-Sleep -Milliseconds 20;$p.Refresh()}
if($p.HasExited){"exited $($p.ExitCode)";exit 1}; $h=$p.MainWindowHandle
function Get-PointParam($x,$y){[IntPtr](([int]$y -shl 16) -bor [int]$x)}
foreach($s in $Steps){$a=$s -split ' '; switch($a[0]){
 'wait'{Start-Sleep -Milliseconds $a[1]}
 'move'{[void][W]::PostMessage($h,0x200,[IntPtr]0,(Get-PointParam $a[1] $a[2]));Start-Sleep -Milliseconds 120}
 'click'{[void][W]::PostMessage($h,0x200,[IntPtr]0,(Get-PointParam $a[1] $a[2]));[void][W]::PostMessage($h,0x201,[IntPtr]1,(Get-PointParam $a[1] $a[2]));[void][W]::PostMessage($h,0x202,[IntPtr]0,(Get-PointParam $a[1] $a[2]));Start-Sleep -Milliseconds 120}
 'key'{[void][W]::PostMessage($h,0x100,[IntPtr][int]$a[1],[IntPtr]1);[void][W]::PostMessage($h,0x101,[IntPtr][int]$a[1],[IntPtr]1);Start-Sleep -Milliseconds 200}
 'hold'{[void][W]::PostMessage($h,0x201,[IntPtr]1,(Get-PointParam $a[1] $a[2]));Start-Sleep -Milliseconds 80}
 'drag'{[void][W]::PostMessage($h,0x200,[IntPtr]1,(Get-PointParam $a[1] $a[2]));Start-Sleep -Milliseconds 200}
 'char'{[void][W]::PostMessage($h,0x102,[IntPtr][int][char]$a[1],[IntPtr]1);Start-Sleep -Milliseconds 200}
 'wheel'{$r=New-Object W+R;[void][W]::GetWindowRect($h,[ref]$r);[void][W]::PostMessage($h,0x20A,[IntPtr]([int]$a[1] -shl 16),(Get-PointParam ($r.L+400) ($r.T+600)));Start-Sleep -Milliseconds 200}
 'size'{[void][W]::SetWindowPos($h,[IntPtr]0,0,0,$a[1],$a[2],0x16);Start-Sleep -Milliseconds 400}
 'shot'{$r=New-Object W+R;[void][W]::GetWindowRect($h,[ref]$r);$b=New-Object Drawing.Bitmap ($r.Rt-$r.L),($r.B-$r.T);$g=[Drawing.Graphics]::FromImage($b);$dc=$g.GetHdc();[void][W]::PrintWindow($h,$dc,2);$g.ReleaseHdc($dc)
   $c=New-Object W+R;[void][W]::GetClientRect($h,[ref]$c);$e=[int](($b.Width-$c.Rt)/2);$o=$b.Clone((New-Object Drawing.Rectangle $e,($b.Height-$c.B-$e),$c.Rt,$c.B),$b.PixelFormat);$o.Save("$OutDir\$($a[1]).png")}
 'measure'{$p.Refresh();$c0=$p.TotalProcessorTime.TotalMilliseconds;$w=[Diagnostics.Stopwatch]::StartNew();Start-Sleep $a[1];$p.Refresh();$m=100*($p.TotalProcessorTime.TotalMilliseconds-$c0)/$w.Elapsed.TotalMilliseconds
   $q=Get-CimInstance Win32_PerfRawData_PerfProc_Process -Filter "IDProcess=$($p.Id)"
   "CPU {0:N2}% of one core = {1:N3}% of PC; private memory {2:N1} MB; working set {3:N1} MB; handles {4}" -f $m,($m/[Environment]::ProcessorCount),($q.WorkingSetPrivate/1MB),($p.WorkingSet64/1MB),$p.HandleCount}
}}
[void]$p.CloseMainWindow();if($p.WaitForExit(4000)){"closed, exit $($p.ExitCode)"}else{"did not close, stopped";$p.Kill()}
