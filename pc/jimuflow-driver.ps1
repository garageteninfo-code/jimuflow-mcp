# JimuFlow driver mouth (2026-12-13)
# Windows PowerShell 5.1 only. Nothing is installed and no file is written. Closing this window stops it.
# What it does:
#  - Connects only to relay.harvest-office.com (wss). It does not open any port on this PC.
#  - Accepts only the fixed functions below. The AI cannot run commands on this PC.
#  - Printing: only PDF / PNG / JPEG sent through the relay, printed with the Windows printer driver.
#  - Scanning: Windows WIA. Images are sent to the relay and not saved on this PC.
#  - Keyboard-type devices: only the devices the person selected. Input from other keyboards is not kept or sent.
#  - Refuses to run as administrator.
# Source: https://github.com/garageteninfo-code/jimuflow-mcp
param(
  [Parameter(Mandatory = $true)][string]$Code,
  [Parameter(Mandatory = $true)][string]$Workspace,
  [string]$Lang = 'en',
  [switch]$Dev
)
$ErrorActionPreference = 'Stop'
$Version = '1.1.0'
$MaxMessage = 8MB
$MaxPrintBytes = 5MB

function Say([string]$s) { Write-Host $s }
function Bye([string]$s) { Write-Host $s -ForegroundColor Yellow; exit 1 }

# Before connecting the texts are bilingual. After connecting, the app sends the texts in the screen language.
$T = @{
  title = 'JimuFlow driver mouth (close this window to stop)'
  admin = 'This window runs as administrator. JimuFlow does not run with administrator rights. Open PowerShell normally and run the line again.'
  ws = 'The workspace in the line is not valid.'
  conn = 'Connecting to relay.harvest-office.com ...'
  fail = 'Could not connect. Get a new line in JimuFlow and run it again.'
  ready = 'Connected. Keep this window open while you use JimuFlow.'
  closed = 'Disconnected. Get a new line in JimuFlow to reconnect.'
  lost = 'Connection lost. Reconnecting automatically.'
  back = 'Reconnected.'
  log = '--- Operations ---'
}
if ($Lang -eq 'ja') {
  $T.title = 'JimuFlow ドライバの口（このウィンドウを閉じると止まります）'
  $T.admin = '管理者として実行されています。JimuFlow は管理者の権限では動きません。PowerShell を通常の方法で開き、もう一度実行してください。'
  $T.ws = '1行の中の作業場所が正しくありません。'
  $T.conn = 'relay.harvest-office.com に接続しています…'
  $T.fail = '接続できませんでした。JimuFlow で新しい1行を表示し、もう一度実行してください。'
  $T.ready = '接続しました。JimuFlow を使う間は、このウィンドウを開いたままにしてください。'
  $T.closed = '切断しました。もう一度つなぐには、JimuFlow で新しい1行を表示してください。'
  $T.lost = '接続が切れました。自動で再接続します。'
  $T.back = '再接続しました。'
  $T.log = '--- 操作の記録 ---'
}
Say $T.title

# 2. Not as administrator
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if ($me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Bye $T.admin }

# 4. Only the relay
if ($Workspace -notmatch '^w-[a-z0-9]{6,32}$') { Bye $T.ws }
$relay = if ($Dev) { "ws://127.0.0.1:8787/w/$Workspace/drv/ws" } else { "wss://relay.harvest-office.com/w/$Workspace/drv/ws" }

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Import-Module PrintManagement -ErrorAction SilentlyContinue

# ---------- Keyboard-type devices (Windows Raw Input) ----------
# Only devices in the watch list produce lines. Others: nothing is kept (in select mode only the device id is reported, never the keys).
Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
public class JfKeyboard : NativeWindow {
  [StructLayout(LayoutKind.Sequential)] struct RAWINPUTDEVICE { public ushort UsagePage; public ushort Usage; public uint Flags; public IntPtr Target; }
  [StructLayout(LayoutKind.Sequential)] struct RAWINPUTHEADER { public uint Type; public uint Size; public IntPtr Device; public IntPtr WParam; }
  [StructLayout(LayoutKind.Sequential)] struct RAWKEYBOARD { public ushort MakeCode; public ushort Flags; public ushort Reserved; public ushort VKey; public uint Message; public uint ExtraInformation; }
  [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterRawInputDevices(RAWINPUTDEVICE[] d, uint n, uint size);
  [DllImport("user32.dll")] static extern uint GetRawInputData(IntPtr h, uint cmd, IntPtr data, ref uint size, uint headerSize);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint GetRawInputDeviceInfo(IntPtr dev, uint cmd, StringBuilder data, ref uint size);
  [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateFile(string name, uint access, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("hid.dll", CharSet = CharSet.Unicode)] static extern bool HidD_GetProductString(IntPtr h, StringBuilder b, int len);

  public static ConcurrentQueue<string[]> Lines = new ConcurrentQueue<string[]>();
  static volatile string[] watch = new string[0];
  static volatile bool selecting = false;
  static Dictionary<IntPtr, string> paths = new Dictionary<IntPtr, string>();
  static Dictionary<IntPtr, StringBuilder> bufs = new Dictionary<IntPtr, StringBuilder>();
  static Dictionary<IntPtr, bool> shift = new Dictionary<IntPtr, bool>();
  static Dictionary<IntPtr, int> typed = new Dictionary<IntPtr, int>();
  static Thread thread;
  static JfKeyboard win;

  public static void SetWatch(string[] list) { watch = list ?? new string[0]; }
  public static void SetSelecting(bool on) { selecting = on; }
  public static string NameOf(string path) {
    IntPtr h = CreateFile(path, 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
    if (h == IntPtr.Zero || h == new IntPtr(-1)) return "";
    var b = new StringBuilder(256);
    string r = HidD_GetProductString(h, b, 512) ? b.ToString() : "";
    CloseHandle(h);
    return r;
  }
  public static void Start() {
    if (thread != null) return;
    thread = new Thread(() => {
      win = new JfKeyboard();
      var cp = new CreateParams(); cp.Parent = new IntPtr(-3);
      win.CreateHandle(cp);
      var d = new RAWINPUTDEVICE[1];
      d[0].UsagePage = 1; d[0].Usage = 6; d[0].Flags = 0x100; d[0].Target = win.Handle;
      RegisterRawInputDevices(d, 1, (uint)Marshal.SizeOf(typeof(RAWINPUTDEVICE)));
      Application.Run();
    });
    thread.IsBackground = true;
    thread.SetApartmentState(ApartmentState.STA);
    thread.Start();
  }
  static string PathOf(IntPtr dev) {
    string p;
    if (paths.TryGetValue(dev, out p)) return p;
    uint size = 0;
    GetRawInputDeviceInfo(dev, 0x20000007, null, ref size);
    var b = new StringBuilder((int)size + 1);
    GetRawInputDeviceInfo(dev, 0x20000007, b, ref size);
    p = b.ToString();
    paths[dev] = p;
    return p;
  }
  static char CharOf(ushort vk, bool sh) {
    if (vk >= 0x60 && vk <= 0x69) return (char)('0' + vk - 0x60);
    if (vk == 0x6E) return '.';
    if (vk == 0x6D) return '-';
    if (vk == 0x6B) return '+';
    if (vk == 0x6F) return '/';
    if (vk == 0x6A) return '*';
    if (vk >= 0x41 && vk <= 0x5A) return sh ? (char)vk : char.ToLowerInvariant((char)vk);
    uint c = MapVirtualKey(vk, 2) & 0x7FFF;
    if (c == 0) return '\0';
    char ch = (char)c;
    if (sh) {
      const string from = "1234567890-=[];',./`\\";
      const string to = "!@#$%^&*()_+{}:\"<>?~|";
      int i = from.IndexOf(ch);
      if (i >= 0) return to[i];
    }
    return ch;
  }
  protected override void WndProc(ref Message m) {
    if (m.Msg == 0x00FF) {
      try { OnInput(m.LParam); } catch { }
    }
    base.WndProc(ref m);
  }
  static void OnInput(IntPtr h) {
    uint hs = (uint)Marshal.SizeOf(typeof(RAWINPUTHEADER));
    uint size = 0;
    GetRawInputData(h, 0x10000003, IntPtr.Zero, ref size, hs);
    if (size == 0) return;
    IntPtr buf = Marshal.AllocHGlobal((int)size);
    try {
      if (GetRawInputData(h, 0x10000003, buf, ref size, hs) != size) return;
      var head = (RAWINPUTHEADER)Marshal.PtrToStructure(buf, typeof(RAWINPUTHEADER));
      if (head.Type != 1 || head.Device == IntPtr.Zero) return;
      var kb = (RAWKEYBOARD)Marshal.PtrToStructure(new IntPtr(buf.ToInt64() + hs), typeof(RAWKEYBOARD));
      bool up = (kb.Flags & 1) != 0;
      string path = PathOf(head.Device);
      bool watched = Array.IndexOf(watch, path) >= 0;
      if (!watched && !selecting) return;
      if (kb.VKey == 0x10 || kb.VKey == 0xA0 || kb.VKey == 0xA1) { shift[head.Device] = !up; return; }
      if (up) return;
      bool enter = kb.VKey == 0x0D || kb.VKey == 0x09;
      if (!watched) {
        // Select mode: only count key presses, never keep the keys
        int n; typed.TryGetValue(head.Device, out n);
        if (enter) { typed[head.Device] = 0; if (n > 0) Lines.Enqueue(new string[] { "select", path, "" }); }
        else typed[head.Device] = n + 1;
        return;
      }
      StringBuilder b;
      if (!bufs.TryGetValue(head.Device, out b)) { b = new StringBuilder(); bufs[head.Device] = b; }
      if (enter) {
        if (b.Length > 0) Lines.Enqueue(new string[] { "line", path, b.ToString() });
        b.Clear();
        return;
      }
      bool sh; shift.TryGetValue(head.Device, out sh);
      char ch = CharOf(kb.VKey, sh);
      if (ch != '\0' && b.Length < 512) b.Append(ch);
    } finally { Marshal.FreeHGlobal(buf); }
  }
}
'@

# ---------- Printers ----------
function Duplex-Name($m) { switch ("$m") { 'OneSided' { 'none' } 'TwoSidedLongEdge' { 'long' } 'TwoSidedShortEdge' { 'short' } default { "$m" } } }
function Get-Printers {
  $default = (New-Object System.Drawing.Printing.PrinterSettings).PrinterName
  @(Get-Printer | Where-Object { $_.Type -ne 'Connection' -or $true } | ForEach-Object {
    $ps = New-Object System.Drawing.Printing.PrinterSettings
    $ps.PrinterName = $_.Name
    $cfg = try { Get-PrintConfiguration -PrinterName $_.Name } catch { $null }
    [ordered]@{
      name = $_.Name; driver = $_.DriverName; port = $_.PortName; status = "$($_.PrinterStatus)"; default = ($_.Name -eq $default)
      valid = $ps.IsValid; color = $ps.SupportsColor; duplex = $ps.CanDuplex; maxCopies = $ps.MaximumCopies
      papers = @($ps.PaperSizes | ForEach-Object { $_.PaperName } | Select-Object -First 60)
      trays = @($ps.PaperSources | ForEach-Object { $_.SourceName } | Select-Object -First 20)
      settings = if ($cfg) { [ordered]@{ color = $cfg.Color; duplex = (Duplex-Name $cfg.DuplexingMode); paper = "$($cfg.PaperSize)"; collate = $cfg.Collate } } else { $null }
    }
  })
}
function Need-Printer([string]$name) {
  if (-not $name -or -not (Get-Printer -Name $name -ErrorAction SilentlyContinue)) { throw "printer not found: $name" }
}
function Set-Defaults($a) {
  Need-Printer $a.printer
  $p = @{ PrinterName = $a.printer }
  if ($null -ne $a.color) { $p.Color = [bool]$a.color }
  if ($a.duplex) { $m = @{ none = 'OneSided'; long = 'TwoSidedLongEdge'; short = 'TwoSidedShortEdge' }[[string]$a.duplex]; if (-not $m) { throw 'duplex must be none, long or short' }; $p.DuplexingMode = $m }
  if ($a.paper) { $p.PaperSize = [string]$a.paper }
  if ($null -ne $a.collate) { $p.Collate = [bool]$a.collate }
  Set-PrintConfiguration @p
  $c = Get-PrintConfiguration -PrinterName $a.printer
  [ordered]@{ color = $c.Color; duplex = (Duplex-Name $c.DuplexingMode); paper = "$($c.PaperSize)"; collate = $c.Collate }
}

# PDF pages to images with Windows.Data.Pdf (part of Windows 10/11)
$script:winrt = $false
function Init-WinRT {
  if ($script:winrt) { return }
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  $null = [Windows.Data.Pdf.PdfDocument, Windows.Data.Pdf, ContentType = WindowsRuntime]
  $null = [Windows.Data.Pdf.PdfPageRenderOptions, Windows.Data.Pdf, ContentType = WindowsRuntime]
  $null = [Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
  $script:asTaskOp = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
  $script:asTaskAct = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' } | Select-Object -First 1
  $script:winrt = $true
}
function Wait-Op($op, [Type]$t) { $task = $script:asTaskOp.MakeGenericMethod($t).Invoke($null, @($op)); $null = $task.Wait(60000); $task.Result }
function Wait-Act($act) { $task = $script:asTaskAct.Invoke($null, @($act)); $null = $task.Wait(60000) }
function Pdf-Images([byte[]]$bytes, [int]$dpi) {
  Init-WinRT
  $ms = New-Object IO.MemoryStream(, $bytes)
  $ras = [System.IO.WindowsRuntimeStreamExtensions]::AsRandomAccessStream($ms)
  $doc = Wait-Op ([Windows.Data.Pdf.PdfDocument]::LoadFromStreamAsync($ras)) ([Windows.Data.Pdf.PdfDocument])
  if ($doc.PageCount -gt 200) { throw 'too many pages (max 200)' }
  $out = @()
  for ($i = 0; $i -lt $doc.PageCount; $i++) {
    $page = $doc.GetPage($i)
    $opt = New-Object Windows.Data.Pdf.PdfPageRenderOptions
    $opt.DestinationWidth = [uint32]([Math]::Round($page.Size.Width / 96 * $dpi))
    $opt.DestinationHeight = [uint32]([Math]::Round($page.Size.Height / 96 * $dpi))
    $st = New-Object Windows.Storage.Streams.InMemoryRandomAccessStream
    Wait-Act ($page.RenderToStreamAsync($st, $opt))
    $net = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($st.GetInputStreamAt(0))
    $copy = New-Object IO.MemoryStream
    $net.CopyTo($copy)
    $copy.Position = 0
    $out += , [System.Drawing.Image]::FromStream($copy)
    $page.Dispose()
  }
  , $out
}
function Head-Ok([byte[]]$b, [string]$mime) {
  if ($b.Length -lt 4) { return $false }
  switch ($mime) {
    'application/pdf' { return $b[0] -eq 0x25 -and $b[1] -eq 0x50 -and $b[2] -eq 0x44 -and $b[3] -eq 0x46 }
    'image/png' { return $b[0] -eq 0x89 -and $b[1] -eq 0x50 -and $b[2] -eq 0x4E -and $b[3] -eq 0x47 }
    'image/jpeg' { return $b[0] -eq 0xFF -and $b[1] -eq 0xD8 -and $b[2] -eq 0xFF }
  }
  $false
}
function Print-File($a) {
  Need-Printer $a.printer
  $mime = [string]$a.mime
  $bytes = [Convert]::FromBase64String([string]$a.data)
  if ($bytes.Length -gt $MaxPrintBytes) { throw 'file too large (max 5 MB)' }
  if (-not (Head-Ok $bytes $mime)) { throw 'only PDF, PNG or JPEG can be printed' }
  $pages = if ($mime -eq 'application/pdf') { Pdf-Images $bytes 300 } else { , @([System.Drawing.Image]::FromStream((New-Object IO.MemoryStream(, $bytes)))) }
  $doc = New-Object System.Drawing.Printing.PrintDocument
  $doc.PrinterSettings.PrinterName = $a.printer
  $doc.DocumentName = if ($a.name) { ([string]$a.name).Substring(0, [Math]::Min(80, ([string]$a.name).Length)) } else { 'JimuFlow' }
  $doc.PrintController = New-Object System.Drawing.Printing.StandardPrintController
  if ($a.copies) { $doc.PrinterSettings.Copies = [int16][Math]::Max(1, [Math]::Min(99, [int]$a.copies)) }
  if ($a.duplex) { $doc.PrinterSettings.Duplex = @{ none = 'Simplex'; long = 'Vertical'; short = 'Horizontal' }[[string]$a.duplex] }
  if ($null -ne $a.color) { $doc.DefaultPageSettings.Color = [bool]$a.color }
  if ($a.paper) {
    $ps = $doc.PrinterSettings.PaperSizes | Where-Object { $_.PaperName -eq [string]$a.paper } | Select-Object -First 1
    if (-not $ps) { throw "paper not available on this printer: $($a.paper)" }
    $doc.DefaultPageSettings.PaperSize = $ps
  }
  if ($a.tray) {
    $src = $doc.PrinterSettings.PaperSources | Where-Object { $_.SourceName -eq [string]$a.tray } | Select-Object -First 1
    if (-not $src) { throw "tray not available on this printer: $($a.tray)" }
    $doc.DefaultPageSettings.PaperSource = $src
  }
  if ($a.landscape) { $doc.DefaultPageSettings.Landscape = $true }
  if ($a.toFile -and -not $Dev) { throw 'toFile is only for tests' }
  if ($a.toFile -and $Dev) { $doc.PrinterSettings.PrintToFile = $true; $doc.PrinterSettings.PrintFileName = [string]$a.toFile } # 試験の時だけ（-Dev）。本番では PC にファイルを書かない（土台の3）
  $script:pi = 0
  $script:pp = $pages
  $doc.add_PrintPage({
      param($s, $e)
      $img = $script:pp[$script:pi]
      $area = $e.PageBounds
      $hard = $e.PageSettings.PrintableArea
      $w = [Math]::Min($area.Width, $hard.Width); $h = [Math]::Min($area.Height, $hard.Height)
      $r = [Math]::Min($w / $img.Width, $h / $img.Height)
      $e.Graphics.DrawImage($img, [single]0, [single]0, [single]($img.Width * $r), [single]($img.Height * $r))
      $script:pi++
      $e.HasMorePages = $script:pi -lt $script:pp.Count
    })
  $doc.Print()
  $n = $pages.Count
  foreach ($p in $pages) { $p.Dispose() }
  $doc.Dispose()
  [ordered]@{ pages = $n; printer = $a.printer }
}
function Get-Jobs($a) {
  Need-Printer $a.printer
  @(Get-PrintJob -PrinterName $a.printer | ForEach-Object { [ordered]@{ id = $_.Id; document = $_.DocumentName; status = "$($_.JobStatus)"; pages = $_.TotalPages; submitted = "$($_.SubmittedTime)" } })
}
function Remove-Job($a) {
  Need-Printer $a.printer
  Remove-PrintJob -PrinterName $a.printer -ID ([int]$a.id)
  [ordered]@{ removed = [int]$a.id }
}

# ---------- Scanners (Windows WIA) ----------
function Get-Scanners {
  $dm = New-Object -ComObject WIA.DeviceManager
  @(foreach ($d in $dm.DeviceInfos) { if ($d.Type -eq 1 -or $d.Type -eq 65535) { [ordered]@{ name = [string]$d.Properties.Item('Name').Value; id = [string]$d.DeviceID } } })
}
function Find-Prop($props, [string]$id) {
  foreach ($p in $props) { if ([string]$p.PropertyID -eq $id) { return $p } }
  $null
}
# Set a scanner setting. For a list of allowed values, the nearest allowed value is used
function Set-Prop($props, [string]$id, $value) {
  $p = Find-Prop $props $id
  if (-not $p -or $p.IsReadOnly) { return $null }
  if ($p.SubType -eq 2) {
    $vals = @($p.SubTypeValues | ForEach-Object { $_ })
    if ($vals.Count) { $value = $vals | Sort-Object { [Math]::Abs([double]$_ - [double]$value) } | Select-Object -First 1 }
  }
  try { $p.Value = $value; return $p.Value } catch { return $null }
}
function Scanner-Info($dev) {
  $item = $dev.Items.Item(1)
  $r = Find-Prop $item.Properties '6147'
  $h = Find-Prop $dev.Properties '3086'
  [ordered]@{ dpi = @(if ($r -and $r.SubType -eq 2) { $r.SubTypeValues | ForEach-Object { $_ } }); feeder = [bool]($h -and ([int]$h.Value -band 1)); flatbed = [bool](-not $h -or ([int]$h.Value -band 2)) }
}
function Scan-Pages($a) {
  $dm = New-Object -ComObject WIA.DeviceManager
  $info = $null
  foreach ($d in $dm.DeviceInfos) { if (($d.Type -eq 1 -or $d.Type -eq 65535) -and [string]$d.Properties.Item('Name').Value -eq [string]$a.scanner) { $info = $d } }
  if (-not $info) { throw "scanner not found: $($a.scanner)" }
  $dev = $info.Connect()
  $feeder = [string]$a.source -eq 'feeder'
  if ($a.source) { $null = Set-Prop $dev.Properties '3088' $(if ($feeder) { 1 } else { 2 }) }
  $item = $dev.Items.Item(1)
  $dpi = Set-Prop $item.Properties '6147' $(if ($a.dpi) { [int]$a.dpi } else { 200 })
  $null = Set-Prop $item.Properties '6148' $dpi
  $mode = [string]$(if ($a.color) { $a.color } else { 'color' })
  $type = @{ color = 3; gray = 2; bw = 0 }[$mode]
  if ($null -eq $type) { throw 'color must be color, gray or bw' }
  $null = Set-Prop $item.Properties '4103' $type
  $png = [string]$a.format -eq 'png'
  $fmt = if ($png) { '{B96B3CAF-0728-11D3-9D7B-0000F81EF32E}' } else { '{B96B3CAE-0728-11D3-9D7B-0000F81EF32E}' }
  $out = @()
  $max = if ($feeder) { 50 } else { 1 }
  for ($i = 0; $i -lt $max; $i++) {
    try { $img = $item.Transfer($fmt) } catch { if ($i -gt 0 -and $_.Exception.HResult -eq -2145320957) { break } else { throw } }
    $b = [byte[]]$img.FileData.BinaryData
    $out += , [ordered]@{ mime = $(if ($png) { 'image/png' } else { 'image/jpeg' }); data = [Convert]::ToBase64String($b); bytes = $b.Length }
    if (($out | Measure-Object -Property bytes -Sum).Sum -gt 5MB) { break }
  }
  [ordered]@{ pages = $out.Count; images = $out; dpi = $dpi }
}

# ---------- 1. Only these functions ----------
function Invoke-Fn([string]$fn, $a) {
  switch ($fn) {
    'printers' { return , @(Get-Printers) }
    'set_defaults' { return Set-Defaults $a }
    'print' { return Print-File $a }
    'jobs' { return , @(Get-Jobs $a) }
    'cancel_job' { return Remove-Job $a }
    'scanners' { return , @(Get-Scanners) }
    'scanner_info' { $dm = New-Object -ComObject WIA.DeviceManager; foreach ($d in $dm.DeviceInfos) { if (($d.Type -eq 1 -or $d.Type -eq 65535) -and [string]$d.Properties.Item('Name').Value -eq [string]$a.scanner) { return Scanner-Info ($d.Connect()) } }; throw "scanner not found: $($a.scanner)" }
    'scan' { return Scan-Pages $a }
    'kb_watch' { [JfKeyboard]::SetWatch(@($a.devices | ForEach-Object { [string]$_ })); [JfKeyboard]::SetSelecting($false); return [ordered]@{ watching = @($a.devices).Count } }
    'kb_select' { [JfKeyboard]::SetSelecting([bool]$a.on); return [ordered]@{ selecting = [bool]$a.on } }
  }
  throw "unknown function: $fn"
}
$Changes = @('set_defaults', 'print', 'cancel_job', 'scan')

# ---------- Connection ----------
# 2026-12-13: if the connection drops (sleep, network, relay update), reconnect automatically while this window is open.
# The reconnect key is kept only in this window's memory, is replaced on every reconnect, and is gone when the window closes.
$script:ws = $null
$script:resume = $null
function Send-Json($o) {
  $s = $o | ConvertTo-Json -Depth 8 -Compress
  $b = [Text.Encoding]::UTF8.GetBytes($s)
  try { $null = $script:ws.SendAsync((New-Object ArraySegment[byte] (, $b)), 'Text', $true, [Threading.CancellationToken]::None).Wait(30000) } catch { }
}
$recvBuf = New-Object byte[] 65536
$script:recvTask = $null
$script:recvMs = New-Object IO.MemoryStream
function Poll-Message([int]$ms) {
  try {
    if (-not $script:recvTask) { $script:recvTask = $script:ws.ReceiveAsync((New-Object ArraySegment[byte] (, $recvBuf)), [Threading.CancellationToken]::None) }
    if (-not $script:recvTask.Wait($ms)) { return $null }
  } catch { $script:recvTask = $null; return 'CLOSE' }
  $r = $script:recvTask.Result
  $script:recvTask = $null
  if ($r.MessageType -eq 'Close') { return 'CLOSE' }
  $script:recvMs.Write($recvBuf, 0, $r.Count)
  if ($script:recvMs.Length -gt $MaxMessage) { return 'CLOSE' }
  if (-not $r.EndOfMessage) { return $null }
  $s = [Text.Encoding]::UTF8.GetString($script:recvMs.ToArray())
  $script:recvMs.SetLength(0)
  $s
}
# Close code from the relay. 4000 and above means stop for good (not allowed, payment, stopped, replaced by a new line).
function Close-Code { try { if ($script:ws -and $script:ws.CloseStatus) { return [int]$script:ws.CloseStatus } } catch { }; return 0 }
# Returns 1 when connected, a close code of 4000 or above when the relay refused, otherwise 0 (try again later).
function Open-Relay($hello) {
  if ($script:ws) { try { $script:ws.Dispose() } catch { } }
  $script:recvTask = $null
  $script:recvMs.SetLength(0)
  $script:ws = New-Object System.Net.WebSockets.ClientWebSocket
  $script:ws.Options.KeepAliveInterval = [TimeSpan]::FromSeconds(20)
  try { $null = $script:ws.ConnectAsync([Uri]$relay, [Threading.CancellationToken]::None).Wait(15000) } catch { }
  if ($script:ws.State -ne 'Open') { return 0 }
  Send-Json $hello
  $first = $null
  for ($i = 0; $i -lt 100 -and -not $first; $i++) { $first = Poll-Message 100 }
  if ($first -and $first -ne 'CLOSE') {
    try { $d = $first | ConvertFrom-Json } catch { $d = $null }
    if ($d -and $d.type -eq 'drv-ready' -and $d.resume) { $script:resume = [string]$d.resume; return 1 }
  }
  $c = Close-Code
  if ($c -ge 4000) { return $c }
  return 0
}
function Drop-Keys { $q = $null; while ([JfKeyboard]::Lines.TryDequeue([ref]$q)) { } }

$info = [ordered]@{ printers = @((Get-Printers) | ForEach-Object { $_.name }); scanners = @((Get-Scanners) | ForEach-Object { $_.name }); version = $Version; windows = [Environment]::OSVersion.VersionString }
Say $T.conn
if ((Open-Relay ([ordered]@{ type = 'drv-hello'; code = $Code; info = $info })) -ne 1) { Bye $T.fail }
[JfKeyboard]::Start()
Say $T.ready
Say ("Printers: " + ($info.printers -join ', '))
Say ("Scanners: " + ($info.scanners -join ', '))
Say $T.log

while ($true) {
  while ($script:ws.State -eq 'Open') {
    $m = Poll-Message 100
    $q = $null
    while ([JfKeyboard]::Lines.TryDequeue([ref]$q)) {
      if ($q[0] -eq 'select') { Send-Json ([ordered]@{ type = 'kb-select'; device = $q[1]; name = [JfKeyboard]::NameOf($q[1]) }) }
      else { Send-Json ([ordered]@{ type = 'kb'; device = $q[1]; line = $q[2]; at = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }) }
    }
    if (-not $m) { continue }
    if ($m -eq 'CLOSE') { break }
    try { $d = $m | ConvertFrom-Json } catch { continue }
    if ($d.type -eq 'texts' -and $d.texts) { foreach ($k in @('ready', 'closed', 'log', 'lost', 'back')) { if ($d.texts.$k) { $T[$k] = [string]$d.texts.$k } }; continue }
    if ($d.type -ne 'call' -or -not $d.rid) { continue }
    $fn = [string]$d.fn
    try {
      $res = Invoke-Fn $fn $d.args
      Send-Json ([ordered]@{ type = 'reply'; rid = $d.rid; ok = $true; result = $res })
      if ($Changes -contains $fn) { Say ("{0:HH:mm} {1} {2}" -f (Get-Date), $fn, ([string]$d.note)) }
    } catch {
      Send-Json ([ordered]@{ type = 'reply'; rid = $d.rid; ok = $false; error = ([string]$_.Exception.Message).Substring(0, [Math]::Min(300, ([string]$_.Exception.Message).Length)) })
      if ($Changes -contains $fn) { Say ("{0:HH:mm} {1} ! {2}" -f (Get-Date), $fn, $_.Exception.Message) }
    }
  }
  if ((Close-Code) -ge 4000) { break }
  Say ("{0:HH:mm} {1}" -f (Get-Date), $T.lost)
  # Try again after 5, 10, 20, 40, then every 60 seconds, for as long as this window is open.
  $wait = 5
  $r = 0
  while ($r -ne 1) {
    $until = (Get-Date).AddSeconds($wait)
    while ((Get-Date) -lt $until) { Start-Sleep -Milliseconds 200; Drop-Keys }
    $r = Open-Relay ([ordered]@{ type = 'drv-hello'; resume = $script:resume; info = $info })
    if ($r -ge 4000) { break }
    $wait = [Math]::Min(60, $wait * 2)
  }
  if ($r -ne 1) { break }
  Say ("{0:HH:mm} {1}" -f (Get-Date), $T.back)
}
Say $T.closed
