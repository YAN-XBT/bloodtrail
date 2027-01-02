# Compares BLOOD TRAIL's numbers with what PowerShell reads on its own. Read-only.
param([Parameter(Mandatory)][string]$Exe)
$ErrorActionPreference='SilentlyContinue'
$bad=New-Object Collections.ArrayList
function Row($what,$bt,$ps,$ok){ $m=if($ok){'ok'}else{'MISMATCH'}; if(!$ok){[void]$bad.Add("$what  bt=$bt  ps=$ps")}; '{0,-44} {1,18} {2,18}  {3}' -f $what,$bt,$ps,$m }
'{0,-44} {1,18} {2,18}' -f 'CHECK','BLOOD TRAIL','POWERSHELL'

$out=[IO.Path]::GetTempFileName()
function Raw { $r=Get-CimInstance Win32_PerfRawData_PerfOS_Processor -Filter "Name='_Total'"; @([double]$r.PercentProcessorTime,[double]$r.Timestamp_Sys100NS) }
$p=Start-Process $Exe '--tsv','--live','--slow' -NoNewWindow -PassThru -RedirectStandardOutput $out
$a=Raw; Start-Sleep -Milliseconds 7600; $b=Raw; $p.WaitForExit()
$os=Get-CimInstance Win32_OperatingSystem
$pw=@{}; Get-CimInstance Win32_PerfRawData_PerfProc_Process | % { $pw[[string]$_.IDProcess]=[double]$_.WorkingSetPrivate }
$net=@(Get-NetTCPConnection -State Established | ? { $_.RemoteAddress -notmatch '^(127\.|::1$|::ffff:127\.|0\.0\.0\.0$|::$)' })
$t=Get-Content $out -Encoding UTF8 | % { ,($_ -split "`t") }
$k=@{}; $t | ? { $_.Count -eq 2 } | % { $k[$_[0]]=$_[1] }
Row 'Total memory, bytes' $k.mem_total ($os.TotalVisibleMemorySize*1KB) ([double]$k.mem_total -eq $os.TotalVisibleMemorySize*1KB)
$u=($os.TotalVisibleMemorySize-$os.FreePhysicalMemory)*1KB
Row 'Used memory, MB (within 2%)' ([int]($k.mem_used/1MB)) ([int]($u/1MB)) ([math]::Abs($k.mem_used-$u)/$u -lt .02)
$cb=100*$k.cpu_busy/$k.cpu_total; $cp=100*(1-($b[0]-$a[0])/($b[1]-$a[1]))
Row 'CPU over 8 s, % (within 1.5 points)' ('{0:N2}' -f $cb) ('{0:N2}' -f $cp) ([math]::Abs($cb-$cp) -lt 1.5)
$df=(Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'").FreeSpace
Row 'Free disk, MB (within 100)' ([int]($k.disk_free/1MB)) ([int]($df/1MB)) ([math]::Abs($k.disk_free-$df) -lt 100MB)
$rows=@($t | ? { $_[0] -eq 'proc' }); $same=0;$off=@();$sb=0;$sp=0
foreach($r in $rows){ if($r[1] -ne '0' -and $pw.ContainsKey($r[1])){ $sb+=$r[2];$sp+=$pw[$r[1]]; if([math]::Abs($r[2]-$pw[$r[1]]) -le [math]::Max(2MB,.05*$pw[$r[1]])){$same++}else{$off+="pid $($r[1]) $((Get-Process -Id $r[1]).ProcessName) bt=$([int]($r[2]/1MB))MB ps=$([int]($pw[$r[1]]/1MB))MB"} } }
Row 'Sum of private memory, MB (within 2%)' ([int]($sb/1MB)) ([int]($sp/1MB)) ([math]::Abs($sb-$sp)/$sp -lt .02)
Row 'Processes with matching private memory' $same ($same+$off.Count) ($off.Count -eq 0)
$off | % { "    $_" }
$r=@($t | ? { $_[0] -eq 'rest' }); $am=0;$an=0; $t | ? { $_[0] -eq 'app' } | % { $am+=[double]$_[2]; $an+=[int]$_[4] }; $rm=0; $r | % { $rm+=[double]$_[3] }
Row 'Apps and system row, processes (less idle)' ($an+$r.Count) ([int]$k.procs-1) ($an+$r.Count -eq [int]$k.procs-1)
Row 'Apps, system row and loose, MB' ([int](($am+$rm+$k.loose)/1MB)) ([int]($k.mem_used/1MB)) ([math]::Abs($am+$rm+$k.loose-$k.mem_used) -lt 1MB)
$cn=@($t | ? { $_[0] -eq 'conn' } | % { "$($_[1]) $($_[2]):$($_[3])" } | sort -Unique)
$pn=@($net | % { "$($_.OwningProcess) $($_.RemoteAddress -replace '%.*','' -replace '^::ffff:(?=\d+\.)',''):$($_.RemotePort)" } | sort -Unique)
$d=@(Compare-Object $cn $pn)
Row 'Remote connections, exact set' $cn.Count $pn.Count ($d.Count -eq 0)
$d | % { "    only in $(if($_.SideIndicator -eq '<='){'BLOOD TRAIL'}else{'PowerShell'}): port $(($_.InputObject -split ':')[-1])" }
Row 'Distinct servers' $k.servers @($net | % { $_.RemoteAddress -replace '%.*','' -replace '^::ffff:(?=\d+\.)','' } | sort -Unique).Count ($d.Count -gt 0 -or [int]$k.servers -eq @($net.RemoteAddress | % {$_ -replace '%.*','' -replace '^::ffff:(?=\d+\.)',''} | sort -Unique).Count)

# Who signed what starts by itself. A program can carry two valid signatures, one in the file and one in a list of Windows. Then either name is right.
$n=0;$same=0;$off=@(); [Console]::OutputEncoding=[Text.Encoding]::UTF8
& $Exe --tsv | ? { $_ -like "start`t*" } | % { $c=$_ -split "`t"; if($c[7] -notlike 'Who signed*'){ $n++; $x=[Environment]::ExpandEnvironmentVariables($c[5]); $f=if($x -match '^"([^"]+)"'){$Matches[1]}elseif($x -match '^(.+?\.exe)'){$Matches[1]}else{$c[6]}
  if($f -notmatch '\\'){ $f="$env:SystemRoot\System32\$f" }; $a=Get-AuthenticodeSignature -LiteralPath $f
  $w=switch("$($a.Status)"){'Valid'{"is signed by $($a.SignerCertificate.GetNameInfo('SimpleName',$false))"}'NotSigned'{'is not signed'}'HashMismatch'{'was changed after it was signed'}default{'is signed by someone Windows does not trust'}}
  # The name in the file itself, if Windows found the file in a list of its own instead.
  $i=try{([Security.Cryptography.X509Certificates.X509Certificate2]([Security.Cryptography.X509Certificates.X509Certificate]::CreateFromSignedFile($f))).GetNameInfo('SimpleName',$false)}catch{}
  if($c[7].EndsWith($w) -or ("$($a.Status)" -eq 'Valid' -and $i -and $c[7].EndsWith("is signed by $i"))){$same++}else{$off+="$($c[1]): bt='$($c[7])' ps='$w'"} } }
Row 'Startup programs with matching signer' $same $n ($off.Count -eq 0); $off | % { "    $_" }

Remove-Item $out
"`n$($bad.Count) mismatch(es)"; $bad
