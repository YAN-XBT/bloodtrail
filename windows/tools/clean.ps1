# Cleans a made-up home full of traps and checks that nothing else is gone. Real files are never touched:
# every path is inside a new folder named bt-fake-..., and the program under test drops all others.
param([Parameter(Mandatory)][string]$Exe)
$ErrorActionPreference='Stop'
Add-Type @'
using System;using System.IO;using System.Runtime.InteropServices;
public static class Age{
[DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)]static extern IntPtr CreateFileW(string p,uint a,uint s,IntPtr x,uint d,uint f,IntPtr t);
[DllImport("kernel32",SetLastError=true)]static extern bool SetFileInformationByHandle(IntPtr h,int c,long[] b,int n);
[DllImport("kernel32")]static extern bool CloseHandle(IntPtr h);
public static void Set(string p,int days){Set(p,days,days);}
public static void Set(string p,int days,int read){long t=DateTime.Now.AddDays(-days).ToFileTime(),r=DateTime.Now.AddDays(-read).ToFileTime();IntPtr h=CreateFileW(p,0x100,7,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
if(h==(IntPtr)(-1)||!SetFileInformationByHandle(h,0,new long[]{t,r,t,t,0},40))throw new Exception("age "+p);CloseHandle(h);}}
'@
$X=Join-Path ([IO.Path]::GetTempPath()) ("bt-fake-"+[guid]::NewGuid().ToString('N').Substring(0,8)); $H="$X\home"; $L="$H\AppData\Local"; $T="$L\Temp"
function F($p,$n=1000){ [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p)); [IO.File]::WriteAllBytes($p,(New-Object byte[] $n)) }
function J($p,$to){ [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p)); [void](New-Item -ItemType Junction -Path $p -Target $to) }
$docs="$H\Documents"; F "$docs\thesis.docx"; F "$docs\photos\cat.jpg"; F "$docs\keep.bin" 5000
# The temp folder.
$go=@("$T\old.tmp","$T\oldset\a.txt","$T\oldset\in\b.txt","$T\OLD set ю.txt","$T\hard.tmp")
$stay=@("$T\new.tmp","$T\mixed\old.txt","$T\mixed\new.txt","$T\withlink\old.txt","$T\open\held.txt","$T\open\other.txt","$T\purse\wallet.dat","$T\purse\old.txt","$T\changed.tmp","$T\swapped.tmp","$T\turned\x.txt","$T\future.tmp")
($go+$stay | ? { $_ -notmatch 'hard\.tmp$' }) | % { F $_ }
[void](New-Item -ItemType HardLink -Path "$T\hard.tmp" -Target "$docs\keep.bin"); J "$T\withlink\docs" $docs; J "$T\doclink" $docs
# A folder goes whole or stays whole, whatever keeps one part of it. A loaded library has no open file.
$whole="$T\grew\old1","$T\grew\old2","$T\ro\x","$T\ro\y","$T\lib\data"; $whole | % { F $_ }; $stay+=$whole+"$T\lib\l.dll","$T\read.txt"; F "$T\read.txt"
Copy-Item "$env:SystemRoot\System32\version.dll" "$T\lib\l.dll"; [void][IO.Directory]::CreateDirectory("$T\grew\empty"); [void][IO.Directory]::CreateDirectory("$T\hollow\a"); [void][IO.Directory]::CreateDirectory("$T\hollow\b")
# Two names of one file: removing the first changes the second.
$twins="$T\twins\one","$T\twins\other"; $twins | % { F $_ }; [void](New-Item -ItemType HardLink -Path "$T\twins\two" -Target "$T\twins\one"); $stay+=$twins+"$T\twins\two"
# Browsers and Discord: passwords and history lie right beside the caches.
$V="$L\Vivaldi\User Data"; $go+="$V\Default\Cache\Cache_Data\f_01","$V\Default\Code Cache\js\x_0","$V\Default\GPUCache\data_1","$V\ShaderCache\data_0"
$stay+="$V\Default\Cookies","$V\Default\History","$V\Default\Login Data","$V\Local State","$V\Profile 1\Cache\Cookies","$V\Profile 1\Cache\f_02","$V\Default\Cache\Cache_Data\late\n_1"
$go[-4..-1]+$stay[-7..-1] | % { F $_ }; J "$V\Profile 2\Cache" $docs; J "$V\Default\Cache\deeper" $docs
$B="$L\BraveSoftware\Brave-Browser\User Data"; F "$B\Default\Cache\f_03"; $stay+="$B\Default\Cache\f_03"
$Z="$L\zen\Profiles\ab.default"; $go+="$Z\cache2\entries\AA"; $stay+="$Z\cookies.sqlite"; F $go[-1]; F $stay[-1]
$D="$H\AppData\Roaming\discordptb"; $go+="$D\Cache\Cache_Data\f_04"; $stay+="$D\Local Storage\token"; F $go[-1]; F $stay[-1]
# What the person marked: a whole cache, one cache file, and something deep in an old temp folder. Letters may differ in size.
$Y="$L\Yandex\YandexBrowser\User Data\Default\Cache"; $marked="$Y\f_05","$Y\in\f_06","$V\Default\GPUCache\mine","$T\mine\deep\x","$T\mine\other"; $marked | % { F $_ }; $stay+=$marked
$list="$H\AppData\Roaming\BloodTrail\keep.txt"
# A cache file that is open, one that changes after the look, one that gets odd company, and a folder that is a link one level higher.
$go+="$D\Code Cache\js\free"; $Z2="$L\zen\Profiles\cd.default\cache2\entries"; $late="$D\Code Cache\js\held","$D\GPUCache\changed","$Z2\BB","$docs\linked\Cache\work"; F $go[-1]; $late | % { F $_ }; $stay+=$late
J "$H\AppData\Roaming\discordcanary" "$docs\linked"
$N="$L\AMD\DxCache"; F "$N\shader.bin"
Get-ChildItem $T -Recurse -Force | ? { !$_.LinkType -or $_.LinkType -eq 'HardLink' } | sort { -$_.FullName.Length } | % { [Age]::Set($_.FullName, 30) }
Get-ChildItem $T -Recurse -Force | ? { $_.LinkType -eq 'Junction' } | % { [Age]::Set($_.FullName, 30) }
[IO.File]::SetAttributes("$T\ro\y",'ReadOnly'); [Age]::Set("$T\ro\y",30); [Age]::Set("$T\read.txt",30,1)
Add-Type '[System.Runtime.InteropServices.DllImport("kernel32",CharSet=System.Runtime.InteropServices.CharSet.Unicode)]public static extern System.IntPtr LoadLibraryW(string p);[System.Runtime.InteropServices.DllImport("kernel32")]public static extern bool FreeLibrary(System.IntPtr h);' -Name Lib -Namespace W
$lib=[W.Lib]::LoadLibraryW("$T\lib\l.dll"); if($lib -eq [IntPtr]::Zero){throw 'library'}; [Age]::Set("$T\lib\l.dll",30)
[Age]::Set("$T\new.tmp",6); [Age]::Set("$T\mixed\new.txt",1); [Age]::Set("$T\future.tmp",-30)
[void][IO.Directory]::CreateDirectory("$X\bin"); Copy-Item "$env:SystemRoot\System32\PING.EXE" "$X\bin\brave.exe"
$own=Start-Process "$X\bin\brave.exe" '-n 60 127.0.0.1' -PassThru -WindowStyle Hidden
$play="$X\steamapps\common\Made up"; [void][IO.Directory]::CreateDirectory($play); Copy-Item "$env:SystemRoot\System32\PING.EXE" "$play\game.exe"; $gamer=Start-Process "$play\game.exe" '-n 60 127.0.0.1' -PassThru -WindowStyle Hidden
$held2=[IO.File]::Open("$D\Code Cache\js\held",'Open','Read','ReadWrite,Delete')
$held=[IO.File]::Open("$T\open\held.txt",'Open','Read','ReadWrite,Delete')
# A Discord that runs on this PC keeps the caches of its other editions as well.
if(Get-Process Discord -ErrorAction SilentlyContinue){ 'note  Discord is open here, so its made-up caches must all stay'; $stay+=@($go | ? { $_ -like "$D\*" }); $go=@($go | ? { $_ -notlike "$D\*" }) }
$bad=0; function Ok($what,$yes){ if($yes){"  ok   $what"}else{"  BAD  $what";$script:bad++} }
function Run($temp,$arg){ $i=New-Object Diagnostics.ProcessStartInfo $Exe,"`"$arg`""; $i.UseShellExecute=$false; $i.RedirectStandardOutput=$true; $i.StandardOutputEncoding=[Text.Encoding]::UTF8
  $i.EnvironmentVariables['TEMP']=$temp; $i.EnvironmentVariables['TMP']=$temp; $i.EnvironmentVariables['LOCALAPPDATA']=$L; $i.EnvironmentVariables['APPDATA']="$H\AppData\Roaming"; $i.EnvironmentVariables['USERPROFILE']=$H; [Diagnostics.Process]::Start($i) }
function All { $s=New-Object Collections.Generic.HashSet[string]; $q=New-Object Collections.Stack; $q.Push($H)
  while($q.Count){ foreach($e in (New-Object IO.DirectoryInfo $q.Pop()).GetFileSystemInfos()){ if($e.Attributes -band 1024){[void]$s.Add($e.FullName+'>')}elseif($e.Attributes -band 16){$q.Push($e.FullName)}else{[void]$s.Add($e.FullName)} } }; ,$s }
try {
  # A temp setting that points at documents.
  $p=Run $docs 'look'; $o=$p.StandardOutput.ReadToEnd(); Ok 'a temp setting that points at documents is refused' ($o -match 'unusual place' -and $o -notmatch "would\tTemp")
  Ok 'shaders stay while a game runs' ($o -match 'note\tGPU shader cache\tAMD DirectX: a game is running' -and $o -notmatch 'would\tGPU shader cache\t.*DxCache'); $gamer.Kill(); $gamer.WaitForExit()
  # A list of marks that is there but cannot be read: nothing may be cleaned.
  [void][IO.Directory]::CreateDirectory($list); $p=Run $T 'look'; $o=$p.StandardOutput.ReadToEnd(); Ok 'marks that cannot be read stop all cleaning' ($o -match 'Cannot read what you chose' -and $o -notmatch 'would'); [IO.Directory]::Delete($list)
  [IO.File]::WriteAllText($list,"# words`r`n$($Y.ToUpper())`r`n$V\Default\GPUCache\mine`r`n$T\mine\deep\x`r`n")
  $before=All
  $p=Run $T "$X\go"; $lines=@(); while(($s=$p.StandardOutput.ReadLine()) -ne $null -and $s -ne 'ready'){ $lines+=$s }
  $after=All; Ok 'looking deletes nothing' ($before.SetEquals($after))
  Ok 'a program that is open keeps its cache' (($lines -match 'note\tBrowser cache\tBrave.*open').Count -gt 0)
  Ok 'a cache behind a linked folder is refused' (($lines -match 'note\tDiscord cache\tDiscord Canary: an unusual place').Count -gt 0)
  $would=@($lines | ? { $_ -like 'would*' } | % { ($_ -split "`t")[2] })
  # Between the look and the yes: one file is written to, one is swapped for another, one folder becomes a link, one file is new.
  [IO.File]::AppendAllText("$T\changed.tmp",'x'); [IO.File]::Delete("$T\swapped.tmp"); F "$T\swapped.tmp"; [Age]::Set("$T\swapped.tmp",30)
  [IO.Directory]::Delete("$T\turned",$true); [void][IO.Directory]::CreateDirectory("$docs\trap"); F "$docs\trap\x.txt"; J "$T\turned" "$docs\trap"; $stay=$stay | ? { $_ -ne "$T\turned\x.txt" }; $stay+="$docs\trap\x.txt"
  F "$V\Default\Cache\Cache_Data\f_new"; $stay+="$V\Default\Cache\Cache_Data\f_new"
  "$T\grew\NEW","$T\hollow\b\NEW" | % { F $_; [Age]::Set($_,30); $stay+=$_ }
  $w=[IO.File]::GetLastWriteTime("$D\GPUCache\changed"); [IO.File]::WriteAllBytes("$D\GPUCache\changed",(New-Object byte[] 1000)); [IO.File]::SetLastWriteTime("$D\GPUCache\changed",$w); F "$Z2\Cookies"; $stay+="$Z2\Cookies"
  $before=All; [void][IO.Directory]::CreateDirectory("$X\go"); $rest=$p.StandardOutput.ReadToEnd(); $p.WaitForExit(); $after=All
  $gone=@($before | ? { !$after.Contains($_) })
  $game=($lines -match 'note\tGPU shader cache\t.*game is running').Count -gt 0
  if(!$game){ $go+="$N\shader.bin" }
  # Files that came to a cache after the look stay; those seen in the look go.
  $go+="$V\Default\Cache\Cache_Data\late\n_1"; $stay=$stay | ? { $_ -ne "$V\Default\Cache\Cache_Data\late\n_1" }
  Ok "exactly the expected files are gone ($($gone.Count) of $($before.Count))" (!(Compare-Object ($gone | sort) ($go | sort)))
  Compare-Object ($gone | sort) ($go | sort) | % { "       $($_.SideIndicator) $($_.InputObject)" }
  $lost=@($stay+"$docs\thesis.docx","$docs\photos\cat.jpg","$docs\keep.bin" | ? { !(Test-Path -LiteralPath $_) }); Ok "every trap is still there ($($stay.Count+3))" (!$lost); $lost | % { "       lost $_" }
  Ok 'the list shown is the list deleted' (!(@($gone | ? { $would -notcontains $_ })))
  Ok 'an emptied old folder is removed' (!(Test-Path "$T\oldset")); Ok 'cache folders themselves stay' (Test-Path "$V\Default\Cache\Cache_Data")
  Ok 'empty folders of one that stays, stay' ((Test-Path "$T\grew\empty") -and (Test-Path "$T\hollow\a"))
  Ok 'a second name frees nothing and the file lives' ((Get-Item "$docs\keep.bin").Length -eq 5000)
  $rest; $lines | ? { $_ -like 'note*' }
} finally { $held.Close(); $held2.Close(); if(!$gamer.HasExited){ $gamer.Kill(); $gamer.WaitForExit() }; [void][W.Lib]::FreeLibrary($lib); if(Test-Path "$T\ro\y"){[IO.File]::SetAttributes("$T\ro\y",'Normal')}; if(!$own.HasExited){ $own.Kill(); $own.WaitForExit() }
  # Links first, so that nothing is ever removed through one.
  $q=New-Object Collections.Stack; $q.Push($X); while($q.Count){ foreach($e in (New-Object IO.DirectoryInfo $q.Pop()).GetDirectories()){ if($e.Attributes -band 1024){[IO.Directory]::Delete($e.FullName)}else{$q.Push($e.FullName)} } }
  if($X -like '*\bt-fake-*'){ [IO.Directory]::Delete($X,$true) } }
if($bad){"$bad BAD";exit 1}else{'all ok'}
