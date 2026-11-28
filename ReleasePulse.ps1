<#PSScriptInfo

.VERSION 1.0.0

.GUID 8f4a9c21-6b3e-4d19-9a72-5e1c8d30b4f7

.AUTHOR waresoft

.COMPANYNAME waresoft

.COPYRIGHT (c) 2026 waresoft. All rights reserved.

.TAGS PSEdition_Desktop PSEdition_Core Windows Windows11 PowerShell WPF GUI GitHub PSGallery Telemetry Analytics Charts DarkMode Utility

.LICENSEURI https://opensource.org/licenses/MIT

.PROJECTURI https://github.com/2civics/Release-Pulse

.RELEASENOTES
v1.0.0

Initial release of **ReleasePulse**, a Windows 10/11 Fluent UI download tracker and trend visualizer for GitHub Releases and PowerShell Gallery packages.

Highlights
- **Unified Telemetry Dashboard:** Aggregates release asset downloads across GitHub repositories and package downloads from PowerShell Gallery with live search, source filtering, KPI summary cards, and optional GitHub Personal Access Token support (5,000 requests/hour).
- **Asset & Version Inspector:** Click any repository or package to inspect individual release tags, attached asset file sizes, publish dates, and per-version PSGallery download counts, with quick Copy URL and Open in Browser actions.
- **Interactive Historical Trend Chart:** Plots cumulative downloads and net gains across 7D, 30D, 90D, or All time with hover crosshair inspection, plus a right-click context menu to jump straight from any dashboard row to its growth curve.
- **Portable Config & CSV History:** Stores settings and snapshot logs in `%LOCALAPPDATA%\ReleasePulse` with automatic `+N` delta tracking, one-click CSV export, and built-in history cleanup and deduplication tools.
- **Adaptive Windows 10/11 Fluent UI:** Supports **Auto** (live system theme sync), **Dark**, and **Light** modes with native DWM dark title bars.
- **PS 5.1 & 7.x Compatible:** Runs with zero external dependencies, non-blocking background API workers, and automatic STA relaunch in your active PowerShell host (`powershell.exe` or `pwsh.exe`).

#>

#Requires -Version 5.1

<#
.SYNOPSIS
    ReleasePulse - Windows 11 Fluent UI Download Tracker & Trend Visualizer for GitHub & PowerShell Gallery (PS 5.1 & 7.x)
.DESCRIPTION
    Track GitHub Releases and PowerShell Gallery download counts in one clean Windows 10/11 WPF dashboard. ReleasePulse pulls live asset and package stats, logs CSV history to chart download growth over time, and supports Auto, Dark, and Light Fluent themes. Runs natively on Windows PowerShell 5.1 and PowerShell 7.x with zero external dependencies.



.PARAMETER Theme
    Initial theme mode: Auto, Dark, or Light. Defaults to saved config value (or Auto).
.PARAMETER ConfigPath
    Optional custom path to ReleasePulse.config.json. Defaults to %LOCALAPPDATA%\ReleasePulse\ReleasePulse.config.json.
.PARAMETER HideConsole
    Hides the attached PowerShell console window on startup (used automatically on STA relaunch).
#>

[CmdletBinding()]
param(
    [ValidateSet('Auto', 'Dark', 'Light')]
    [string]$Theme = 'Auto',

    [string]$ConfigPath = '',

    [switch]$HideConsole,

    [switch]$ShowConsole
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CurrentPowerShellHostPath {
    $exeName = if ($PSVersionTable.PSVersion.Major -ge 6 -or $PSVersionTable.PSEdition -eq 'Core') {
        'pwsh.exe'
    }
    else {
        'powershell.exe'
    }

    $psHomeCandidate = Join-Path $PSHOME $exeName
    if (Test-Path -LiteralPath $psHomeCandidate -PathType Leaf) {
        return $psHomeCandidate
    }

    $procPath = (Get-Process -Id $PID).Path
    if ($procPath -and (Test-Path -LiteralPath $procPath -PathType Leaf)) {
        return $procPath
    }

    return $exeName
}

# Ensure Single-Threaded Apartment (STA) and hidden console window (works in both PS 5.1 and 7.x)
$needsSta  = ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA)
$needsHide = (-not $HideConsole -and -not $ShowConsole)
if ($needsSta -or $needsHide) {
    $hostExe = Get-CurrentPowerShellHostPath
    $scriptPath = $MyInvocation.MyCommand.Path
    if ($scriptPath) {
        $winStyle    = if ($ShowConsole) { 'Normal' } else { 'Hidden' }
        $consoleFlag = if ($ShowConsole) { '-ShowConsole' } else { '-HideConsole' }
        $argList     = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$scriptPath`" -Theme $Theme $consoleFlag"
        if (-not [string]::IsNullOrWhiteSpace($ConfigPath)) {
            $argList += " -ConfigPath `"$ConfigPath`""
        }
        Start-Process -FilePath $hostExe -WindowStyle $winStyle -ArgumentList $argList
        exit
    }
}

# Enforce TLS 1.2 for Windows PowerShell 5.1 API calls
try {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
}
catch {
    # Handled natively by OS on newer .NET runtimes
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

# Native Windows 11 DWM Chrome & INotifyPropertyChanged Theme Manager (C# 5 for PS 5.1 + PS 7.x)
if (-not ([System.Management.Automation.PSTypeName]'ReleasePulse.ThemeManager').Type) {
    $wpfRefs = @(
        [System.Windows.Window].Assembly.Location,
        [System.Windows.Media.SolidColorBrush].Assembly.Location,
        [System.Windows.DependencyObject].Assembly.Location,
        [System.Windows.Markup.IUriContext].Assembly.Location,
        [System.ComponentModel.INotifyPropertyChanged].Assembly.Location,
        [System.ComponentModel.TypeConverter].Assembly.Location
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique

    Add-Type -ReferencedAssemblies $wpfRefs -TypeDefinition @"
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows.Media;

namespace ReleasePulse {
    public static class NativeMethods {
        [DllImport("dwmapi.dll", PreserveSig = true)]
        public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        [DllImport("kernel32.dll")]
        public static extern IntPtr GetConsoleWindow();

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        public static void HideConsoleWindow() {
            IntPtr hwnd = GetConsoleWindow();
            if (hwnd != IntPtr.Zero) {
                ShowWindow(hwnd, 0);
            }
        }

        public static void ApplyWindowChromeAttributes(IntPtr hwnd, bool darkMode) {
            if (hwnd == IntPtr.Zero) return;
            int useDark = darkMode ? 1 : 0;
            if (DwmSetWindowAttribute(hwnd, 20, ref useDark, sizeof(int)) != 0) {
                DwmSetWindowAttribute(hwnd, 19, ref useDark, sizeof(int));
            }
            int cornerPref = 2; // DWMWCP_ROUND
            DwmSetWindowAttribute(hwnd, 33, ref cornerPref, sizeof(int));
        }
    }

    public class ThemeManager : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;

        public SolidColorBrush BgBrush { get; private set; }
        public SolidColorBrush SurfaceBrush { get; private set; }
        public SolidColorBrush CardBrush { get; private set; }
        public SolidColorBrush CardHoverBrush { get; private set; }
        public SolidColorBrush InputBrush { get; private set; }
        public SolidColorBrush BorderBrush { get; private set; }
        public SolidColorBrush TextBrush { get; private set; }
        public SolidColorBrush MutedBrush { get; private set; }
        public SolidColorBrush AccentBrush { get; private set; }
        public SolidColorBrush AccentHoverBrush { get; private set; }
        public SolidColorBrush AccentTextBrush { get; private set; }
        public SolidColorBrush SelectedBgBrush { get; private set; }
        public SolidColorBrush SelectedBdBrush { get; private set; }
        public SolidColorBrush ScrollThumbBrush { get; private set; }
        public SolidColorBrush RowAltBrush { get; private set; }
        public SolidColorBrush GitHubPillBgBrush { get; private set; }
        public SolidColorBrush GitHubPillFgBrush { get; private set; }
        public SolidColorBrush PsgPillBgBrush { get; private set; }
        public SolidColorBrush PsgPillFgBrush { get; private set; }
        public SolidColorBrush DeltaPositiveBrush { get; private set; }
        public SolidColorBrush OverlayBgBrush { get; private set; }

        public ThemeManager() {
            Configure(true);
        }

        private static SolidColorBrush MakeBrush(string hex) {
            string h = hex.TrimStart('#');
            byte a = 255;
            int offset = 0;
            if (h.Length == 8) {
                a = Convert.ToByte(h.Substring(0, 2), 16);
                offset = 2;
            }
            byte r = Convert.ToByte(h.Substring(offset, 2), 16);
            byte g = Convert.ToByte(h.Substring(offset + 2, 2), 16);
            byte b = Convert.ToByte(h.Substring(offset + 4, 2), 16);
            SolidColorBrush brush = new SolidColorBrush(Color.FromArgb(a, r, g, b));
            brush.Freeze();
            return brush;
        }

        private void OnPropertyChanged(string name) {
            PropertyChangedEventHandler handler = PropertyChanged;
            if (handler != null) {
                handler(this, new PropertyChangedEventArgs(name));
            }
        }

        public void Configure(bool darkMode) {
            if (darkMode) {
                BgBrush            = MakeBrush("#121418");
                SurfaceBrush       = MakeBrush("#1A1D24");
                CardBrush          = MakeBrush("#21252E");
                CardHoverBrush     = MakeBrush("#2A2F3B");
                InputBrush         = MakeBrush("#161920");
                BorderBrush        = MakeBrush("#2E3440");
                TextBrush          = MakeBrush("#F3F4F6");
                MutedBrush         = MakeBrush("#9CA3AF");
                AccentBrush        = MakeBrush("#38BDF8");
                AccentHoverBrush   = MakeBrush("#0EA5E9");
                AccentTextBrush    = MakeBrush("#0B1120");
                SelectedBgBrush    = MakeBrush("#1E3A52");
                SelectedBdBrush    = MakeBrush("#38BDF8");
                ScrollThumbBrush   = MakeBrush("#3B4252");
                RowAltBrush        = MakeBrush("#171A21");
                GitHubPillBgBrush  = MakeBrush("#2D2244");
                GitHubPillFgBrush  = MakeBrush("#C49BFF");
                PsgPillBgBrush     = MakeBrush("#143829");
                PsgPillFgBrush     = MakeBrush("#4ADE80");
                DeltaPositiveBrush = MakeBrush("#4ADE80");
                OverlayBgBrush     = MakeBrush("#CC0B0D11");
            }
            else {
                BgBrush            = MakeBrush("#F1F5F9");
                SurfaceBrush       = MakeBrush("#FFFFFF");
                CardBrush          = MakeBrush("#FFFFFF");
                CardHoverBrush     = MakeBrush("#F8FAFC");
                InputBrush         = MakeBrush("#F8FAFC");
                BorderBrush        = MakeBrush("#CBD5E1");
                TextBrush          = MakeBrush("#0F172A");
                MutedBrush         = MakeBrush("#64748B");
                AccentBrush        = MakeBrush("#0284C7");
                AccentHoverBrush   = MakeBrush("#0369A1");
                AccentTextBrush    = MakeBrush("#FFFFFF");
                SelectedBgBrush    = MakeBrush("#E0F2FE");
                SelectedBdBrush    = MakeBrush("#0284C7");
                ScrollThumbBrush   = MakeBrush("#CBD5E1");
                RowAltBrush        = MakeBrush("#F8FAFC");
                GitHubPillBgBrush  = MakeBrush("#F3E8FF");
                GitHubPillFgBrush  = MakeBrush("#6E40C9");
                PsgPillBgBrush     = MakeBrush("#DCFCE7");
                PsgPillFgBrush     = MakeBrush("#15803D");
                DeltaPositiveBrush = MakeBrush("#15803D");
                OverlayBgBrush     = MakeBrush("#880F172A");
            }
            OnPropertyChanged(string.Empty);
        }
    }
}
"@
}

if ($HideConsole) {
    [ReleasePulse.NativeMethods]::HideConsoleWindow()
}

# ---------------------------------------------------------------------------
# AppData Paths, Configuration & Snapshot History Helpers
# ---------------------------------------------------------------------------

$script:AppDataDir = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'ReleasePulse'
if (-not (Test-Path -LiteralPath $script:AppDataDir -PathType Container)) {
    New-Item -ItemType Directory -Path $script:AppDataDir -Force | Out-Null
}

if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path -Path $script:AppDataDir -ChildPath 'ReleasePulse.config.json'
}
else {
    $customCfgDir = Split-Path -Parent -Path $ConfigPath
    if (-not [string]::IsNullOrWhiteSpace($customCfgDir) -and -not (Test-Path -LiteralPath $customCfgDir -PathType Container)) {
        New-Item -ItemType Directory -Path $customCfgDir -Force | Out-Null
    }
}
$script:HistoryPath = Join-Path -Path $script:AppDataDir -ChildPath 'ReleasePulse.history.csv'

function Export-CsvCompat {
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [psobject]$InputObject,

        [Parameter(Mandatory)]
        [string]$Path,

        [switch]$Append
    )
    begin {
        $items = New-Object 'System.Collections.Generic.List[PSObject]'
    }
    process {
        if ($null -ne $InputObject) {
            $items.Add($InputObject)
        }
    }
    end {
        if ($items.Count -eq 0) {
            return
        }
        $params = @{
            LiteralPath = $Path
            Encoding    = 'UTF8'
        }
        if ($Append) {
            $params['Append'] = $true
        }
        # PowerShell 5.1 writes #TYPE headers unless -NoTypeInformation is set; PS 6+ omits them by default and marks the switch obsolete
        if ($PSVersionTable.PSVersion.Major -lt 6) {
            $params['NoTypeInformation'] = $true
        }
        $items | Export-Csv @params
    }
}

function Get-DefaultConfig {
    return [PSCustomObject]@{
        GitHubUsername           = ''
        PSGalleryUsername        = ''
        GitHubToken              = ''
        Theme                    = 'Auto'
        AutoRefreshOnStartup     = $true
        SaveHistorySnapshots     = $true
        IncludeZeroDownloadRepos = $true
    }
}

function Import-AppConfig {
    param([string]$Path)
    $defaults = Get-DefaultConfig
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $defaults | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Path -Encoding UTF8
        return $defaults
    }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        $cfg = Get-DefaultConfig
        foreach ($prop in $defaults.PSObject.Properties.Name) {
            if ($null -ne $raw.PSObject.Properties[$prop]) {
                $cfg.$prop = $raw.$prop
            }
        }
        return $cfg
    }
    catch {
        return $defaults
    }
}

function Export-AppConfig {
    param(
        [PSCustomObject]$ConfigObj,
        [string]$Path
    )
    $ConfigObj | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Import-HistoryRecords {
    param([string]$Path)
    $list = New-Object 'System.Collections.Generic.List[PSObject]'
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $list
    }
    try {
        $rows = @(Import-Csv -LiteralPath $Path)
        foreach ($r in $rows) {
            if ($null -eq $r) { continue }
            if ([string]::IsNullOrWhiteSpace($r.Timestamp) -or [string]::IsNullOrWhiteSpace($r.Platform) -or [string]::IsNullOrWhiteSpace($r.Name)) {
                continue
            }
            $dt = [datetime]::MinValue
            if (-not [datetime]::TryParse($r.Timestamp, [ref]$dt)) {
                continue
            }
            $dl = [long]0
            [void][long]::TryParse([string]$r.Downloads, [ref]$dl)

            $list.Add([PSCustomObject]@{
                TimestampText = $r.Timestamp.Trim()
                Timestamp     = $dt
                Platform      = $r.Platform.Trim()
                Name          = $r.Name.Trim()
                Version       = [string]$r.Version
                Downloads     = $dl
            })
        }
    }
    catch {
        # Ignore malformed rows
    }
    return $list
}

function Get-PreviousSnapshotMap {
    param([string]$Path)
    $map = @{}
    $records = Import-HistoryRecords -Path $Path
    foreach ($r in $records) {
        $key = "$($r.Platform)|$($r.Name)"
        $map[$key] = [long]$r.Downloads
    }
    return $map
}

function Save-SnapshotHistory {
    param(
        [array]$Items,
        [string]$Path
    )
    if ($null -eq $Items -or @($Items).Count -eq 0) {
        return
    }
    $stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $records = foreach ($item in $Items) {
        [PSCustomObject]@{
            Timestamp = $stamp
            Platform  = $item.Platform
            Name      = $item.Name
            Version   = $item.Version
            Downloads = $item.Downloads
        }
    }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $records | Export-CsvCompat -Path $Path -Append
    }
    else {
        $records | Export-CsvCompat -Path $Path
    }
}

# ---------------------------------------------------------------------------
# System Theme Helpers
# ---------------------------------------------------------------------------

function Get-WindowsIsDarkMode {
    try {
        $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        $val = Get-ItemPropertyValue -Path $regPath -Name 'AppsUseLightTheme' -ErrorAction Stop
        return ($val -eq 0)
    }
    catch {
        return $true
    }
}

function Resolve-UseDarkMode {
    param([string]$Mode)
    switch ($Mode) {
        'Dark'  { return $true }
        'Light' { return $false }
        default { return (Get-WindowsIsDarkMode) }
    }
}

# ---------------------------------------------------------------------------
# WPF Fluent UI Definition (Data-Bound to INotifyPropertyChanged ThemeManager)
# ---------------------------------------------------------------------------

$themeAssemblyName = [ReleasePulse.ThemeManager].Assembly.GetName().Name

$xamlString = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:rp="clr-namespace:ReleasePulse;assembly=$themeAssemblyName"
        Title="ReleasePulse"
        Width="1240" Height="840"
        MinWidth="980" MinHeight="680"
        WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI"
        FontSize="13"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True">

    <Window.Resources>
        <rp:ThemeManager x:Key="Theme"/>

        <!-- Slim Modern ScrollBar -->
        <Style TargetType="{x:Type ScrollBar}">
            <Setter Property="Width" Value="8"/>
            <Setter Property="MinWidth" Value="8"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ScrollBar}">
                        <Grid Background="Transparent" Margin="1,2">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb>
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="{x:Type Thumb}">
                                                <Border Background="{Binding ScrollThumbBrush, Source={StaticResource Theme}}" CornerRadius="4"/>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Primary Accent Button -->
        <Style x:Key="PrimaryButton" TargetType="Button">
            <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding AccentTextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="15,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="{Binding AccentHoverBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- Secondary Surface Button -->
        <Style x:Key="SecondaryButton" TargetType="Button">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="13,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="7"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- Segmented Pill RadioButton -->
        <Style x:Key="PillRadio" TargetType="RadioButton">
            <Setter Property="Foreground" Value="{Binding MutedBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="12,5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="5" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsChecked" Value="True">
                    <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="Foreground" Value="{Binding AccentTextBrush, Source={StaticResource Theme}}"/>
                </Trigger>
                <MultiTrigger>
                    <MultiTrigger.Conditions>
                        <Condition Property="IsMouseOver" Value="True"/>
                        <Condition Property="IsChecked" Value="False"/>
                    </MultiTrigger.Conditions>
                    <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
                </MultiTrigger>
            </Style.Triggers>
        </Style>

        <!-- Modern Rounded TextBox -->
        <Style x:Key="ModernTextBox" TargetType="TextBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="CaretBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="7">
                            <ScrollViewer x:Name="PART_ContentHost" Margin="2,0" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsKeyboardFocused" Value="True">
                    <Setter Property="BorderBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- Modern ComboBox -->
        <Style x:Key="ModernComboBox" TargetType="ComboBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton x:Name="ToggleButton"
                                          Focusable="False"
                                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                                          ClickMode="Press">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border Background="{Binding InputBrush, Source={StaticResource Theme}}"
                                                BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                                                BorderThickness="1"
                                                CornerRadius="7">
                                            <TextBlock Text="&#xE70D;"
                                                       FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets"
                                                       FontSize="11"
                                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"
                                                       HorizontalAlignment="Right"
                                                       VerticalAlignment="Center"
                                                       Margin="0,0,10,0"/>
                                        </Border>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter IsHitTestVisible="False"
                                              Content="{TemplateBinding SelectionBoxItem}"
                                              ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                              Margin="11,0,28,0"
                                              VerticalAlignment="Center"
                                              HorizontalAlignment="Left"/>
                            <Popup x:Name="Popup"
                                   Placement="Bottom"
                                   IsOpen="{TemplateBinding IsDropDownOpen}"
                                   AllowsTransparency="True"
                                   Focusable="False"
                                   PopupAnimation="Fade">
                                <Border Background="{Binding CardBrush, Source={StaticResource Theme}}"
                                        BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                                        BorderThickness="1"
                                        CornerRadius="7"
                                        Margin="0,4,0,0"
                                        MinWidth="{TemplateBinding ActualWidth}">
                                    <ScrollViewer MaxHeight="260">
                                        <ItemsPresenter/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBoxItem">
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBoxItem">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" CornerRadius="5" Margin="3,2">
                            <ContentPresenter/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsHighlighted" Value="True">
                    <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- Modern CheckBox -->
        <Style x:Key="ModernCheckBox" TargetType="CheckBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="Box"
                                    Width="18" Height="18"
                                    CornerRadius="5"
                                    Background="{TemplateBinding Background}"
                                    BorderBrush="{TemplateBinding BorderBrush}"
                                    BorderThickness="1">
                                <TextBlock x:Name="CheckGlyph"
                                           Text="&#xE73E;"
                                           FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets"
                                           FontSize="11"
                                           Foreground="{Binding AccentTextBrush, Source={StaticResource Theme}}"
                                           HorizontalAlignment="Center"
                                           VerticalAlignment="Center"
                                           Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Margin="9,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="CheckGlyph" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsChecked" Value="True">
                    <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="BorderBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- Fluent ContextMenu & MenuItem -->
        <Style TargetType="ContextMenu">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="4"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ContextMenu">
                        <Border Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="8"
                                Padding="{TemplateBinding Padding}">
                            <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Cycle"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="MenuItem">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="MenuItem">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                CornerRadius="5"
                                Padding="{TemplateBinding Padding}"
                                Margin="1">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="22"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <ContentPresenter Grid.Column="0" ContentSource="Icon" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                                <ContentPresenter Grid.Column="1" ContentSource="Header" VerticalAlignment="Center"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="Separator">
            <Setter Property="Height" Value="1"/>
            <Setter Property="Margin" Value="6,4"/>
            <Setter Property="Background" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Separator">
                        <Border Height="1" Background="{TemplateBinding Background}" Margin="{TemplateBinding Margin}"/>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Fluent Card -->
        <Style x:Key="FluentCard" TargetType="Border">
            <Setter Property="Background" Value="{Binding SurfaceBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="10"/>
            <Setter Property="Padding" Value="16,14"/>
        </Style>

        <!-- Fluent DataGrid -->
        <Style TargetType="DataGrid">
            <Setter Property="Background" Value="{Binding SurfaceBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="RowBackground" Value="{Binding SurfaceBrush, Source={StaticResource Theme}}"/>
            <Setter Property="AlternatingRowBackground" Value="{Binding RowAltBrush, Source={StaticResource Theme}}"/>
            <Setter Property="GridLinesVisibility" Value="Horizontal"/>
            <Setter Property="HorizontalGridLinesBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="HeadersVisibility" Value="Column"/>
            <Setter Property="AutoGenerateColumns" Value="False"/>
            <Setter Property="IsReadOnly" Value="True"/>
            <Setter Property="SelectionMode" Value="Single"/>
            <Setter Property="SelectionUnit" Value="FullRow"/>
            <Setter Property="CanUserAddRows" Value="False"/>
            <Setter Property="CanUserDeleteRows" Value="False"/>
            <Setter Property="CanUserResizeRows" Value="False"/>
            <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
            <Setter Property="RowHeight" Value="40"/>
        </Style>

        <Style TargetType="DataGridColumnHeader">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding MutedBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Padding" Value="12,10"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="DataGridColumnHeader">
                        <Border Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                Padding="{TemplateBinding Padding}">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <ContentPresenter Grid.Column="0" VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
                                <TextBlock x:Name="SortArrow"
                                           Grid.Column="1"
                                           FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets"
                                           FontSize="10"
                                           Foreground="{Binding AccentBrush, Source={StaticResource Theme}}"
                                           VerticalAlignment="Center"
                                           Margin="6,0,0,0"
                                           Visibility="Collapsed"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                                <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
                            </Trigger>
                            <Trigger Property="SortDirection" Value="Ascending">
                                <Setter TargetName="SortArrow" Property="Visibility" Value="Visible"/>
                                <Setter TargetName="SortArrow" Property="Text" Value="&#xE70E;"/>
                            </Trigger>
                            <Trigger Property="SortDirection" Value="Descending">
                                <Setter TargetName="SortArrow" Property="Visibility" Value="Visible"/>
                                <Setter TargetName="SortArrow" Property="Text" Value="&#xE70D;"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="DataGridRow">
            <Setter Property="BorderThickness" Value="0"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                </Trigger>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="{Binding SelectedBgBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="DataGridCell">
            <Setter Property="Padding" Value="12,0"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="DataGridCell">
                        <Border Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
                            <ContentPresenter VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>
    </Window.Resources>

    <Window.Background>
        <Binding Path="BgBrush" Source="{StaticResource Theme}"/>
    </Window.Background>
    <Window.Foreground>
        <Binding Path="TextBrush" Source="{StaticResource Theme}"/>
    </Window.Foreground>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- TOP HEADER BAR -->
        <Border Grid.Row="0"
                Background="{Binding SurfaceBrush, Source={StaticResource Theme}}"
                BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                BorderThickness="0,0,0,1"
                Padding="22,14">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <Grid Grid.Column="0" VerticalAlignment="Center" Margin="0,0,16,0">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Border Grid.Column="0" Width="38" Height="38" CornerRadius="9" Background="{Binding AccentBrush, Source={StaticResource Theme}}" Margin="0,0,13,0">
                        <TextBlock Text="&#xE896;"
                                   FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets"
                                   FontSize="18"
                                   Foreground="{Binding AccentTextBrush, Source={StaticResource Theme}}"
                                   HorizontalAlignment="Center"
                                   VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                        <TextBlock Text="ReleasePulse" FontSize="18" FontWeight="SemiBold" Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                        <TextBlock x:Name="TxtSubtitle" Text="GitHub Releases &amp; PowerShell Gallery Telemetry" FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
                    </StackPanel>
                </Grid>

                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <Button x:Name="BtnSettings" Style="{StaticResource SecondaryButton}" Margin="0,0,8,0">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE713;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                            <TextBlock Text="Settings" FontSize="12"/>
                        </StackPanel>
                    </Button>

                    <Button x:Name="BtnExportCsv" Style="{StaticResource SecondaryButton}" Margin="0,0,10,0">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xEDE1;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                            <TextBlock Text="Export CSV" FontSize="12"/>
                        </StackPanel>
                    </Button>

                    <!-- Theme Segmented Control -->
                    <Border Background="{Binding InputBrush, Source={StaticResource Theme}}"
                            BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                            BorderThickness="1"
                            CornerRadius="7"
                            Padding="3"
                            Margin="0,0,10,0">
                        <StackPanel Orientation="Horizontal">
                            <RadioButton x:Name="RbThemeAuto" Content="Auto" Style="{StaticResource PillRadio}" GroupName="ThemeGroup" IsChecked="True"/>
                            <RadioButton x:Name="RbThemeDark" Content="Dark" Style="{StaticResource PillRadio}" GroupName="ThemeGroup" Margin="2,0"/>
                            <RadioButton x:Name="RbThemeLight" Content="Light" Style="{StaticResource PillRadio}" GroupName="ThemeGroup"/>
                        </StackPanel>
                    </Border>

                    <Button x:Name="BtnRefresh" Style="{StaticResource PrimaryButton}">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE72C;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                            <TextBlock Text="Refresh Data" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>
                </StackPanel>
            </Grid>
        </Border>

        <!-- VIEW NAVIGATION BAR -->
        <Border Grid.Row="1" Background="{Binding BgBrush, Source={StaticResource Theme}}" Padding="22,14,22,4">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <!-- Primary View Switcher: Dashboard vs Trend Chart -->
                <Border Grid.Column="0"
                        Background="{Binding SurfaceBrush, Source={StaticResource Theme}}"
                        BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                        BorderThickness="1"
                        CornerRadius="8"
                        Padding="4">
                    <StackPanel Orientation="Horizontal">
                        <RadioButton x:Name="RbViewDashboard" Style="{StaticResource PillRadio}" GroupName="MainViewGroup" IsChecked="True" Padding="14,6">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock Text="&#xE80A;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                                <TextBlock Text="Dashboard" FontSize="12.5" VerticalAlignment="Center"/>
                            </StackPanel>
                        </RadioButton>
                        <RadioButton x:Name="RbViewTrends" Style="{StaticResource PillRadio}" GroupName="MainViewGroup" Margin="4,0,0,0" Padding="14,6">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock Text="&#xE9D2;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                                <TextBlock Text="Trend Chart" FontSize="12.5" VerticalAlignment="Center"/>
                            </StackPanel>
                        </RadioButton>
                    </StackPanel>
                </Border>

                <!-- Dashboard Search & Source Filter Bar (Visible on Dashboard Tab) -->
                <Grid x:Name="DashboardFilterBar" Grid.Column="1" Grid.ColumnSpan="2" Margin="14,0,0,0">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <Grid Grid.Column="0" Margin="0,0,12,0">
                        <TextBox x:Name="TxtSearch" Style="{StaticResource ModernTextBox}" Padding="32,7,30,7"/>
                        <TextBlock Text="&#xE721;"
                                   FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets"
                                   FontSize="13"
                                   Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"
                                   Margin="12,0,0,0"
                                   VerticalAlignment="Center"
                                   HorizontalAlignment="Left"
                                   IsHitTestVisible="False"/>
                        <TextBlock x:Name="TxtSearchPlaceholder"
                                   Text="Filter repositories and packages by name, type, or version..."
                                   Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"
                                   Margin="35,0,0,0"
                                   VerticalAlignment="Center"
                                   HorizontalAlignment="Left"
                                   IsHitTestVisible="False"/>
                        <Button x:Name="BtnClearSearch"
                                Content="&#xE711;"
                                FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets"
                                FontSize="10"
                                Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"
                                Background="Transparent"
                                BorderThickness="0"
                                Cursor="Hand"
                                Width="26" Height="26"
                                Margin="0,0,4,0"
                                HorizontalAlignment="Right"
                                VerticalAlignment="Center"
                                Visibility="Collapsed"/>
                    </Grid>

                    <Border Grid.Column="1"
                            Background="{Binding SurfaceBrush, Source={StaticResource Theme}}"
                            BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                            BorderThickness="1"
                            CornerRadius="8"
                            Padding="4">
                        <StackPanel Orientation="Horizontal">
                            <RadioButton x:Name="RbSourceAll" Content="All Sources" Style="{StaticResource PillRadio}" GroupName="SourceGroup" IsChecked="True"/>
                            <RadioButton x:Name="RbSourceGitHub" Content="GitHub" Style="{StaticResource PillRadio}" GroupName="SourceGroup" Margin="2,0"/>
                            <RadioButton x:Name="RbSourcePsg" Content="PSGallery" Style="{StaticResource PillRadio}" GroupName="SourceGroup"/>
                        </StackPanel>
                    </Border>
                </Grid>

                <!-- Trend Controls Bar (Visible on Trend Chart Tab) -->
                <Grid x:Name="TrendFilterBar" Grid.Column="1" Grid.ColumnSpan="2" Margin="14,0,0,0" Visibility="Collapsed">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <ComboBox x:Name="CmbTrendTarget" Grid.Column="0" Style="{StaticResource ModernComboBox}" Margin="0,0,10,0"/>

                    <!-- Metric Mode: Cumulative vs Net Gain -->
                    <Border Grid.Column="1"
                            Background="{Binding SurfaceBrush, Source={StaticResource Theme}}"
                            BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                            BorderThickness="1"
                            CornerRadius="8"
                            Padding="4"
                            Margin="0,0,10,0">
                        <StackPanel Orientation="Horizontal">
                            <RadioButton x:Name="RbTrendCumulative" Content="Cumulative" Style="{StaticResource PillRadio}" GroupName="TrendMetricGroup" IsChecked="True"/>
                            <RadioButton x:Name="RbTrendGain" Content="Net Gain (+)" Style="{StaticResource PillRadio}" GroupName="TrendMetricGroup" Margin="2,0,0,0"/>
                        </StackPanel>
                    </Border>

                    <!-- Date Range Filter -->
                    <Border Grid.Column="2"
                            Background="{Binding SurfaceBrush, Source={StaticResource Theme}}"
                            BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                            BorderThickness="1"
                            CornerRadius="8"
                            Padding="4"
                            Margin="0,0,10,0">
                        <StackPanel Orientation="Horizontal">
                            <RadioButton x:Name="RbRange7D" Content="7D" Style="{StaticResource PillRadio}" GroupName="TrendRangeGroup"/>
                            <RadioButton x:Name="RbRange30D" Content="30D" Style="{StaticResource PillRadio}" GroupName="TrendRangeGroup" Margin="2,0"/>
                            <RadioButton x:Name="RbRange90D" Content="90D" Style="{StaticResource PillRadio}" GroupName="TrendRangeGroup" Margin="0,0,2,0"/>
                            <RadioButton x:Name="RbRangeAll" Content="All" Style="{StaticResource PillRadio}" GroupName="TrendRangeGroup" IsChecked="True"/>
                        </StackPanel>
                    </Border>

                    <Button x:Name="BtnReloadHistory" Grid.Column="3" Style="{StaticResource SecondaryButton}" ToolTip="Reload ReleasePulse.history.csv from disk">
                        <TextBlock Text="&#xE72C;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13"/>
                    </Button>
                </Grid>
            </Grid>
        </Border>

        <!-- MAIN WORKSPACE AREA -->
        <Grid Grid.Row="2">

            <!-- VIEW 1: LIVE DASHBOARD -->
            <Grid x:Name="ViewDashboard" Visibility="Visible">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                    <RowDefinition Height="215"/>
                </Grid.RowDefinitions>

                <!-- KPI SUMMARY CARDS -->
                <Grid Grid.Row="0" Margin="22,10,22,12">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>

                    <Border Grid.Column="0" Style="{StaticResource FluentCard}">
                        <StackPanel>
                            <TextBlock Text="COMBINED DOWNLOADS" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="KpiTotalValue" Text="0" FontSize="28" FontWeight="Bold"
                                       Margin="0,4,0,2" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="KpiTotalSub" Text="Across all tracked projects" FontSize="12"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="2" Style="{StaticResource FluentCard}">
                        <StackPanel>
                            <TextBlock Text="GITHUB RELEASES" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="KpiGitHubValue" Text="0" FontSize="28" FontWeight="Bold"
                                       Margin="0,4,0,2" Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="KpiGitHubSub" Text="0 repositories tracked" FontSize="12"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="4" Style="{StaticResource FluentCard}">
                        <StackPanel>
                            <TextBlock Text="POWERSHELL GALLERY" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="KpiPsgValue" Text="0" FontSize="28" FontWeight="Bold"
                                       Margin="0,4,0,2" Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="KpiPsgSub" Text="0 packages tracked" FontSize="12"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="6" Style="{StaticResource FluentCard}">
                        <StackPanel>
                            <TextBlock Text="TOP PERFORMING" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="KpiTopValue" Text="--" FontSize="20" FontWeight="Bold"
                                       TextTrimming="CharacterEllipsis"
                                       Margin="0,8,0,6" Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="KpiTopSub" Text="Waiting for telemetry" FontSize="12"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </Border>
                </Grid>

                <!-- MAIN DATA GRID WITH RIGHT-CLICK CONTEXT MENU -->
                <Border Grid.Row="1" Margin="22,0,22,12" CornerRadius="10" ClipToBounds="True">
                    <DataGrid x:Name="ItemsGrid">
                        <DataGrid.ContextMenu>
                            <ContextMenu x:Name="GridContextMenu">
                                <MenuItem x:Name="CtxViewTrend" Header="View Trend Chart">
                                    <MenuItem.Icon>
                                        <TextBlock Text="&#xE9D2;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                                    </MenuItem.Icon>
                                </MenuItem>
                                <Separator/>
                                <MenuItem x:Name="CtxOpenWeb" Header="Open in Browser">
                                    <MenuItem.Icon>
                                        <TextBlock Text="&#xE8A7;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13"/>
                                    </MenuItem.Icon>
                                </MenuItem>
                                <MenuItem x:Name="CtxCopyUrl" Header="Copy URL">
                                    <MenuItem.Icon>
                                        <TextBlock Text="&#xE8C8;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13"/>
                                    </MenuItem.Icon>
                                </MenuItem>
                            </ContextMenu>
                        </DataGrid.ContextMenu>

                        <DataGrid.Columns>
                            <DataGridTemplateColumn Header="Source" Width="115" SortMemberPath="Platform">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <Border CornerRadius="5" Padding="8,3" HorizontalAlignment="Left"
                                                Background="{Binding PillBg}">
                                            <TextBlock Text="{Binding Platform}"
                                                       FontSize="11" FontWeight="SemiBold"
                                                       Foreground="{Binding PillFg}"/>
                                        </Border>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>

                            <DataGridTextColumn Header="Project / Package" Binding="{Binding Name}" Width="2*" FontWeight="SemiBold"/>
                            <DataGridTextColumn Header="Type" Binding="{Binding Kind}" Width="130"/>
                            <DataGridTextColumn Header="Latest Version" Binding="{Binding Version}" Width="125"/>
                            <DataGridTextColumn Header="Releases / Latest" Binding="{Binding SubCountText}" Width="150"/>

                            <DataGridTextColumn Header="Total Downloads"
                                                Binding="{Binding Downloads, StringFormat={}{0:N0}}"
                                                Width="140" FontWeight="Bold"/>

                            <DataGridTemplateColumn Header="Delta" Width="95" SortMemberPath="Delta">
                                <DataGridTemplateColumn.CellTemplate>
                                    <DataTemplate>
                                        <TextBlock Text="{Binding DeltaDisplay}"
                                                   FontWeight="SemiBold"
                                                   Foreground="{Binding DeltaPositiveBrush, Source={StaticResource Theme}}"/>
                                    </DataTemplate>
                                </DataGridTemplateColumn.CellTemplate>
                            </DataGridTemplateColumn>

                            <DataGridTextColumn Header="Last Updated" Binding="{Binding LastUpdated}" Width="130"/>
                        </DataGrid.Columns>
                    </DataGrid>
                </Border>

                <!-- BOTTOM RELEASE ASSET / PACKAGE INSPECTOR -->
                <Border Grid.Row="2" Margin="22,0,22,14" Style="{StaticResource FluentCard}">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <Grid Grid.Row="0" Margin="0,0,0,10">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>

                            <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
                                <TextBlock x:Name="DetailHeaderTitle"
                                           Text="Asset &amp; Version Breakdown"
                                           FontSize="14" FontWeight="SemiBold"
                                           Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                                <TextBlock x:Name="DetailHeaderSub"
                                           Text="  -  Select any row above to inspect individual release assets or package versions"
                                           FontSize="12" VerticalAlignment="Center"
                                           Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            </StackPanel>

                            <StackPanel Grid.Column="1" Orientation="Horizontal">
                                <Button x:Name="BtnViewItemTrend" Style="{StaticResource SecondaryButton}" Padding="10,4" Margin="0,0,8,0" IsEnabled="False" ToolTip="Jump to historical download trend chart for selected item">
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock Text="&#xE9D2;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,6,0"/>
                                        <TextBlock Text="View Trend" FontSize="12" FontWeight="SemiBold"/>
                                    </StackPanel>
                                </Button>
                                <Button x:Name="BtnCopyUrl" Style="{StaticResource SecondaryButton}" Padding="10,4" Margin="0,0,8,0" IsEnabled="False">
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock Text="&#xE8C8;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,0,6,0"/>
                                        <TextBlock Text="Copy URL" FontSize="12"/>
                                    </StackPanel>
                                </Button>
                                <Button x:Name="BtnOpenWeb" Style="{StaticResource SecondaryButton}" Padding="10,4" IsEnabled="False">
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock Text="&#xE8A7;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,0,6,0"/>
                                        <TextBlock Text="Open in Browser" FontSize="12"/>
                                    </StackPanel>
                                </Button>
                            </StackPanel>
                        </Grid>

                        <Grid Grid.Row="1">
                            <TextBlock x:Name="DetailEmptyText"
                                       Text="Click a GitHub repository or PowerShell Gallery package to inspect release tags, attached assets, file sizes, and version download counts."
                                       VerticalAlignment="Center" HorizontalAlignment="Center"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>

                            <DataGrid x:Name="DetailBreakdownList" Visibility="Collapsed" RowHeight="32">
                                <DataGrid.Columns>
                                    <DataGridTextColumn Header="Release / Version" Binding="{Binding Tag}" Width="150" FontWeight="SemiBold"/>
                                    <DataGridTextColumn Header="Asset / Detail" Binding="{Binding AssetName}" Width="2*"/>
                                    <DataGridTextColumn Header="Size / Metric" Binding="{Binding SizeText}" Width="140"/>
                                    <DataGridTextColumn Header="Published" Binding="{Binding Published}" Width="130"/>
                                    <DataGridTextColumn Header="Downloads" Binding="{Binding Count, StringFormat={}{0:N0}}" Width="120" FontWeight="Bold"/>
                                </DataGrid.Columns>
                            </DataGrid>
                        </Grid>
                    </Grid>
                </Border>
            </Grid>

            <!-- VIEW 2: HISTORICAL DOWNLOAD TREND CHART -->
            <Grid x:Name="ViewTrends" Visibility="Collapsed">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <!-- TREND KPI STRIP -->
                <Grid Grid.Row="0" Margin="22,10,22,12">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="12"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>

                    <Border Grid.Column="0" Style="{StaticResource FluentCard}">
                        <StackPanel>
                            <TextBlock Text="STARTING SNAPSHOT" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="TrendStartValue" Text="--" FontSize="24" FontWeight="Bold"
                                       Margin="0,4,0,2" Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="TrendStartSub" Text="No history recorded" FontSize="12"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="2" Style="{StaticResource FluentCard}">
                        <StackPanel>
                            <TextBlock Text="LATEST SNAPSHOT" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="TrendEndValue" Text="--" FontSize="24" FontWeight="Bold"
                                       Margin="0,4,0,2" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="TrendEndSub" Text="No history recorded" FontSize="12"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="4" Style="{StaticResource FluentCard}">
                        <StackPanel>
                            <TextBlock Text="PERIOD GROWTH" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="TrendGrowthValue" Text="--" FontSize="24" FontWeight="Bold"
                                       Margin="0,4,0,2" Foreground="{Binding DeltaPositiveBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="TrendGrowthSub" Text="Delta across selected window" FontSize="12"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="6" Style="{StaticResource FluentCard}">
                        <StackPanel>
                            <TextBlock Text="SNAPSHOT POINTS" FontSize="11" FontWeight="SemiBold"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="TrendPointsValue" Text="0" FontSize="24" FontWeight="Bold"
                                       Margin="0,4,0,2" Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                            <TextBlock x:Name="TrendPointsSub" Text="ReleasePulse.history.csv" FontSize="12"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </Border>
                </Grid>

                <!-- INTERACTIVE VECTOR CHART CARD -->
                <Border Grid.Row="1" Margin="22,0,22,14" Style="{StaticResource FluentCard}" Padding="20,16">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <Grid Grid.Row="0" Margin="0,0,0,10">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0">
                                <TextBlock x:Name="ChartHeaderTitle"
                                           Text="Historical Download Growth"
                                           FontSize="15" FontWeight="SemiBold"
                                           Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                                <TextBlock x:Name="ChartHeaderSub"
                                           Text="Hover anywhere over the chart to inspect snapshot timestamps and per-run download gains"
                                           FontSize="12"
                                           Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"
                                           Margin="0,2,0,0"/>
                            </StackPanel>
                            <TextBlock x:Name="ChartCsvPathBadge"
                                       Grid.Column="1"
                                       VerticalAlignment="Center"
                                       FontSize="11.5"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </Grid>

                        <Grid Grid.Row="1" ClipToBounds="True">
                            <Canvas x:Name="ChartCanvas" Background="Transparent"/>

                            <TextBlock x:Name="ChartEmptyText"
                                       Text="No snapshot history found in ReleasePulse.history.csv yet. Click Refresh Data with history logging enabled in Settings to record your first data point."
                                       TextWrapping="Wrap"
                                       MaxWidth="520"
                                       TextAlignment="Center"
                                       VerticalAlignment="Center"
                                       HorizontalAlignment="Center"
                                       Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>

                            <!-- Floating Hover Inspection Card -->
                            <Border x:Name="ChartHoverCard"
                                    Visibility="Collapsed"
                                    IsHitTestVisible="False"
                                    HorizontalAlignment="Left"
                                    VerticalAlignment="Top"
                                    Background="{Binding CardBrush, Source={StaticResource Theme}}"
                                    BorderBrush="{Binding AccentBrush, Source={StaticResource Theme}}"
                                    BorderThickness="1"
                                    CornerRadius="8"
                                    Padding="12,8">
                                <StackPanel>
                                    <TextBlock x:Name="HoverTimeText" FontSize="11.5" FontWeight="SemiBold"
                                               Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                                    <TextBlock x:Name="HoverValueText" FontSize="15" FontWeight="Bold"
                                               Foreground="{Binding TextBrush, Source={StaticResource Theme}}" Margin="0,2,0,1"/>
                                    <TextBlock x:Name="HoverDeltaText" FontSize="11.5" FontWeight="SemiBold"
                                               Foreground="{Binding DeltaPositiveBrush, Source={StaticResource Theme}}"/>
                                </StackPanel>
                            </Border>
                        </Grid>
                    </Grid>
                </Border>
            </Grid>
        </Grid>

        <!-- STATUS FOOTER -->
        <Border Grid.Row="3"
                Background="{Binding SurfaceBrush, Source={StaticResource Theme}}"
                BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                BorderThickness="0,1,0,0"
                Padding="22,9">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <Ellipse x:Name="StatusDot" Grid.Column="0" Width="8" Height="8" Fill="#38BDF8" VerticalAlignment="Center" Margin="0,0,9,0"/>
                <TextBlock x:Name="TxtStatus" Grid.Column="1" Text="Ready." FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="TxtRateLimit" Grid.Column="2" Text="GitHub API: --" FontSize="11.5" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="14,0,0,0"/>
                <TextBlock x:Name="TxtLastSync" Grid.Column="3" Text="Last sync: Never" FontSize="11.5" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="14,0,0,0"/>
                <TextBlock x:Name="TxtHostBadge" Grid.Column="4" FontSize="11.5" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="14,0,0,0"/>
            </Grid>
        </Border>

        <!-- SETTINGS MODAL OVERLAY -->
        <Grid x:Name="SettingsOverlay" Grid.Row="0" Grid.RowSpan="4"
              Background="{Binding OverlayBgBrush, Source={StaticResource Theme}}"
              Visibility="Collapsed">
            <Border Width="540"
                    VerticalAlignment="Center" HorizontalAlignment="Center"
                    Style="{StaticResource FluentCard}"
                    Padding="24">
                <StackPanel>
                    <TextBlock Text="Configuration Settings" FontSize="18" FontWeight="SemiBold"
                               Foreground="{Binding TextBrush, Source={StaticResource Theme}}" Margin="0,0,0,3"/>
                    <TextBlock x:Name="TxtConfigLocation" Text="Saved to %LOCALAPPDATA%\ReleasePulse\ReleasePulse.config.json" FontSize="11.5"
                               Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" TextTrimming="CharacterEllipsis" Margin="0,0,0,16"/>

                    <TextBlock Text="GitHub Username" FontSize="12" FontWeight="SemiBold" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" Margin="0,0,0,5"/>
                    <TextBox x:Name="CfgGitHubUserBox" Style="{StaticResource ModernTextBox}" Margin="0,0,0,12"/>

                    <TextBlock Text="PowerShell Gallery Username" FontSize="12" FontWeight="SemiBold" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" Margin="0,0,0,5"/>
                    <TextBox x:Name="CfgPsgUserBox" Style="{StaticResource ModernTextBox}" Margin="0,0,0,12"/>

                    <TextBlock Text="GitHub Personal Access Token (Optional - raises rate limit to 5,000/hr)"
                               FontSize="12" FontWeight="SemiBold" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" Margin="0,0,0,5"/>
                    <TextBox x:Name="CfgGitHubTokenBox" Style="{StaticResource ModernTextBox}" Margin="0,0,0,14"/>

                    <CheckBox x:Name="CfgSaveHistoryCheck"
                              Content="Save snapshot history to ReleasePulse.history.csv (enables Delta &amp; Trend Chart)"
                              Style="{StaticResource ModernCheckBox}" Margin="0,0,0,9"/>

                    <CheckBox x:Name="CfgIncludeZeroCheck"
                              Content="Include GitHub repositories with 0 release asset downloads"
                              Style="{StaticResource ModernCheckBox}" Margin="0,0,0,16"/>

                    <!-- HISTORY MAINTENANCE SECTION -->
                    <Border Background="{Binding CardBrush, Source={StaticResource Theme}}"
                            BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}"
                            BorderThickness="1"
                            CornerRadius="8"
                            Padding="14,12"
                            Margin="0,0,0,20">
                        <StackPanel>
                            <Grid Margin="0,0,0,8">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="History Maintenance" FontSize="12.5" FontWeight="SemiBold"
                                           Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                                <TextBlock x:Name="TxtHistoryStats" Grid.Column="1" Text="0 rows" FontSize="11.5"
                                           HorizontalAlignment="Right" VerticalAlignment="Center"
                                           Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            </Grid>

                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <ComboBox x:Name="CmbHistoryCleanupMode" Grid.Column="0" Style="{StaticResource ModernComboBox}" SelectedIndex="1" Margin="0,0,8,0">
                                    <ComboBoxItem Content="Keep last 30 days" Tag="30"/>
                                    <ComboBoxItem Content="Keep last 90 days" Tag="90"/>
                                    <ComboBoxItem Content="Keep last 180 days" Tag="180"/>
                                    <ComboBoxItem Content="Keep last 365 days" Tag="365"/>
                                    <ComboBoxItem Content="Deduplicate unchanged snapshots" Tag="DEDUPE"/>
                                    <ComboBoxItem Content="Clear all history" Tag="ALL"/>
                                </ComboBox>
                                <Button x:Name="BtnPruneHistory" Grid.Column="1" Style="{StaticResource SecondaryButton}" Padding="14,7">
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock Text="&#xE74D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,0,6,0"/>
                                        <TextBlock Text="Clean Up" FontSize="12" FontWeight="SemiBold"/>
                                    </StackPanel>
                                </Button>
                            </Grid>
                        </StackPanel>
                    </Border>

                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <Button x:Name="BtnOpenDataFolder" Grid.Column="0" Content="Open Data Folder" Style="{StaticResource SecondaryButton}"/>
                        <Button x:Name="BtnSettingsCancel" Grid.Column="2" Content="Cancel" Style="{StaticResource SecondaryButton}" Width="95" Margin="0,0,8,0"/>
                        <Button x:Name="BtnSettingsSave" Grid.Column="3" Content="Save &amp; Refresh" Style="{StaticResource PrimaryButton}"/>
                    </Grid>
                </StackPanel>
            </Border>
        </Grid>
    </Grid>
</Window>
"@

# ---------------------------------------------------------------------------
# Load XAML & Bind Controls
# ---------------------------------------------------------------------------

[xml]$xmlDoc = $xamlString
$nodeReader = New-Object System.Xml.XmlNodeReader($xmlDoc)
$window = [System.Windows.Markup.XamlReader]::Load($nodeReader)
$themeMgr = $window.Resources['Theme']

$txtSubtitle           = $window.FindName('TxtSubtitle')
$btnSettings           = $window.FindName('BtnSettings')
$btnExportCsv          = $window.FindName('BtnExportCsv')
$rbThemeAuto           = $window.FindName('RbThemeAuto')
$rbThemeDark           = $window.FindName('RbThemeDark')
$rbThemeLight          = $window.FindName('RbThemeLight')
$btnRefresh            = $window.FindName('BtnRefresh')

$rbViewDashboard       = $window.FindName('RbViewDashboard')
$rbViewTrends          = $window.FindName('RbViewTrends')
$dashboardFilterBar    = $window.FindName('DashboardFilterBar')
$trendFilterBar        = $window.FindName('TrendFilterBar')
$viewDashboard         = $window.FindName('ViewDashboard')
$viewTrends            = $window.FindName('ViewTrends')

$txtSearch             = $window.FindName('TxtSearch')
$txtSearchPlaceholder  = $window.FindName('TxtSearchPlaceholder')
$btnClearSearch        = $window.FindName('BtnClearSearch')
$rbSourceAll           = $window.FindName('RbSourceAll')
$rbSourceGitHub        = $window.FindName('RbSourceGitHub')
$rbSourcePsg           = $window.FindName('RbSourcePsg')

$kpiTotalValue         = $window.FindName('KpiTotalValue')
$kpiTotalSub           = $window.FindName('KpiTotalSub')
$kpiGitHubValue        = $window.FindName('KpiGitHubValue')
$kpiGitHubSub          = $window.FindName('KpiGitHubSub')
$kpiPsgValue           = $window.FindName('KpiPsgValue')
$kpiPsgSub             = $window.FindName('KpiPsgSub')
$kpiTopValue           = $window.FindName('KpiTopValue')
$kpiTopSub             = $window.FindName('KpiTopSub')

$itemsGrid             = $window.FindName('ItemsGrid')
$gridContextMenu       = $window.FindName('GridContextMenu')
$ctxViewTrend          = $window.FindName('CtxViewTrend')
$ctxOpenWeb            = $window.FindName('CtxOpenWeb')
$ctxCopyUrl            = $window.FindName('CtxCopyUrl')

$detailHeaderTitle     = $window.FindName('DetailHeaderTitle')
$detailHeaderSub       = $window.FindName('DetailHeaderSub')
$btnViewItemTrend      = $window.FindName('BtnViewItemTrend')
$btnCopyUrl            = $window.FindName('BtnCopyUrl')
$btnOpenWeb            = $window.FindName('BtnOpenWeb')
$detailEmptyText       = $window.FindName('DetailEmptyText')
$detailBreakdownList   = $window.FindName('DetailBreakdownList')

$cmbTrendTarget        = $window.FindName('CmbTrendTarget')
$rbTrendCumulative     = $window.FindName('RbTrendCumulative')
$rbTrendGain           = $window.FindName('RbTrendGain')
$rbRange7D             = $window.FindName('RbRange7D')
$rbRange30D            = $window.FindName('RbRange30D')
$rbRange90D            = $window.FindName('RbRange90D')
$rbRangeAll            = $window.FindName('RbRangeAll')
$btnReloadHistory      = $window.FindName('BtnReloadHistory')

$trendStartValue       = $window.FindName('TrendStartValue')
$trendStartSub         = $window.FindName('TrendStartSub')
$trendEndValue         = $window.FindName('TrendEndValue')
$trendEndSub           = $window.FindName('TrendEndSub')
$trendGrowthValue      = $window.FindName('TrendGrowthValue')
$trendGrowthSub        = $window.FindName('TrendGrowthSub')
$trendPointsValue      = $window.FindName('TrendPointsValue')
$trendPointsSub        = $window.FindName('TrendPointsSub')

$chartHeaderTitle      = $window.FindName('ChartHeaderTitle')
$chartHeaderSub        = $window.FindName('ChartHeaderSub')
$chartCsvPathBadge     = $window.FindName('ChartCsvPathBadge')
$chartCanvas           = $window.FindName('ChartCanvas')
$chartEmptyText        = $window.FindName('ChartEmptyText')
$chartHoverCard        = $window.FindName('ChartHoverCard')
$hoverTimeText         = $window.FindName('HoverTimeText')
$hoverValueText        = $window.FindName('HoverValueText')
$hoverDeltaText        = $window.FindName('HoverDeltaText')

$statusDot             = $window.FindName('StatusDot')
$txtStatus             = $window.FindName('TxtStatus')
$txtRateLimit          = $window.FindName('TxtRateLimit')
$txtLastSync           = $window.FindName('TxtLastSync')
$txtHostBadge          = $window.FindName('TxtHostBadge')

$settingsOverlay       = $window.FindName('SettingsOverlay')
$txtConfigLocation     = $window.FindName('TxtConfigLocation')
$cfgGitHubUserBox      = $window.FindName('CfgGitHubUserBox')
$cfgPsgUserBox         = $window.FindName('CfgPsgUserBox')
$cfgGitHubTokenBox     = $window.FindName('CfgGitHubTokenBox')
$cfgSaveHistoryCheck   = $window.FindName('CfgSaveHistoryCheck')
$cfgIncludeZeroCheck   = $window.FindName('CfgIncludeZeroCheck')
$txtHistoryStats       = $window.FindName('TxtHistoryStats')
$cmbHistoryCleanupMode = $window.FindName('CmbHistoryCleanupMode')
$btnPruneHistory       = $window.FindName('BtnPruneHistory')
$btnOpenDataFolder     = $window.FindName('BtnOpenDataFolder')
$btnSettingsCancel     = $window.FindName('BtnSettingsCancel')
$btnSettingsSave       = $window.FindName('BtnSettingsSave')

# ---------------------------------------------------------------------------
# State & UI Logic
# ---------------------------------------------------------------------------

$script:Config = Import-AppConfig -Path $ConfigPath
if ($PSBoundParameters.ContainsKey('Theme')) {
    $script:Config.Theme = $Theme
    Export-AppConfig -ConfigObj $script:Config -Path $ConfigPath
}

$txtConfigLocation.Text  = "Saved to $ConfigPath"
$chartCsvPathBadge.Text  = $script:HistoryPath
$script:CurrentThemeMode = $script:Config.Theme
$script:AllItems         = @()
$script:SelectedItem     = $null
$script:ActiveJob        = $null
$script:HistoryRecords   = New-Object 'System.Collections.Generic.List[PSObject]'
$script:PlottedPoints    = New-Object 'System.Collections.Generic.List[PSObject]'
$script:CrosshairLine    = $null
$script:HoverRing        = $null
$script:PollTimer        = New-Object System.Windows.Threading.DispatcherTimer
$script:PollTimer.Interval = [TimeSpan]::FromMilliseconds(120)

$psVer = "$($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)"
$editionLabel = $PSVersionTable.PSEdition
$txtHostBadge.Text = "PowerShell $psVer ($editionLabel)"

function Set-Status {
    param(
        [string]$Message,
        [ValidateSet('Info', 'Success', 'Error')][string]$Level = 'Info'
    )
    $txtStatus.Text = $Message
    $hex = switch ($Level) {
        'Success' { '#22C55E' }
        'Error'   { '#EF4444' }
        default   { '#38BDF8' }
    }
    $color = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
    $brush = New-Object System.Windows.Media.SolidColorBrush($color)
    $brush.Freeze()
    $statusDot.Fill = $brush
}

function Update-HistoryStatsLabel {
    if (-not (Test-Path -LiteralPath $script:HistoryPath -PathType Leaf)) {
        $txtHistoryStats.Text = 'No history file yet'
        $btnPruneHistory.IsEnabled = $false
        return
    }
    $fi = Get-Item -LiteralPath $script:HistoryPath
    $sizeKb = [math]::Round(($fi.Length / 1KB), 1)
    $rowCount = $script:HistoryRecords.Count
    $snapSet = @{}
    foreach ($rec in $script:HistoryRecords) {
        $snapSet[$rec.TimestampText] = $true
    }
    $txtHistoryStats.Text = "$($rowCount.ToString('N0')) rows / $($snapSet.Count) snapshots ($sizeKb KB)"
    $btnPruneHistory.IsEnabled = ($rowCount -gt 0)
}

function Show-SettingsModal {
    $cfgGitHubUserBox.Text         = $script:Config.GitHubUsername
    $cfgPsgUserBox.Text            = $script:Config.PSGalleryUsername
    $cfgGitHubTokenBox.Text        = $script:Config.GitHubToken
    $cfgSaveHistoryCheck.IsChecked = [bool]$script:Config.SaveHistorySnapshots
    $cfgIncludeZeroCheck.IsChecked = [bool]$script:Config.IncludeZeroDownloadRepos
    Update-HistoryStatsLabel
    $settingsOverlay.Visibility    = [System.Windows.Visibility]::Visible
}

function Update-TrendTargetCombo {
    param([string]$PreferredKey = '')

    $prevKey = $PreferredKey
    if ([string]::IsNullOrWhiteSpace($prevKey) -and $null -ne $cmbTrendTarget.SelectedItem) {
        $prevKey = [string]$cmbTrendTarget.SelectedItem.Key
    }

    $options = New-Object 'System.Collections.Generic.List[PSObject]'
    $options.Add([PSCustomObject]@{ Key = 'ALL'; Label = 'All Projects (Combined Total)' })
    $options.Add([PSCustomObject]@{ Key = 'PLATFORM|GitHub'; Label = 'GitHub Releases (Platform Total)' })
    $options.Add([PSCustomObject]@{ Key = 'PLATFORM|PSGallery'; Label = 'PowerShell Gallery (Platform Total)' })

    $seen = @{}
    foreach ($rec in $script:HistoryRecords) {
        $k = "ITEM|$($rec.Platform)|$($rec.Name)"
        if (-not $seen.ContainsKey($k)) {
            $seen[$k] = [PSCustomObject]@{
                Key      = $k
                Platform = $rec.Platform
                Name     = $rec.Name
                Label    = "[$($rec.Platform)] $($rec.Name)"
            }
        }
    }

    # Also include live dashboard items so jumping to a brand-new item still selects it cleanly
    foreach ($live in @($script:AllItems)) {
        if ($null -eq $live) { continue }
        $k = "ITEM|$($live.Platform)|$($live.Name)"
        if (-not $seen.ContainsKey($k)) {
            $seen[$k] = [PSCustomObject]@{
                Key      = $k
                Platform = $live.Platform
                Name     = $live.Name
                Label    = "[$($live.Platform)] $($live.Name)"
            }
        }
    }

    $sortedItems = @($seen.Values | Sort-Object -Property Platform, Name)
    foreach ($itemOpt in $sortedItems) {
        $options.Add($itemOpt)
    }

    $cmbTrendTarget.DisplayMemberPath = 'Label'
    $cmbTrendTarget.ItemsSource = $options

    $selectedIdx = 0
    if (-not [string]::IsNullOrWhiteSpace($prevKey)) {
        for ($i = 0; $i -lt $options.Count; $i++) {
            if ($options[$i].Key -eq $prevKey) {
                $selectedIdx = $i
                break
            }
        }
    }
    $cmbTrendTarget.SelectedIndex = $selectedIdx
}

function Show-ItemTrendChart {
    param([PSCustomObject]$Item)
    if ($null -eq $Item) {
        return
    }
    $targetKey = "ITEM|$($Item.Platform)|$($Item.Name)"
    Update-TrendTargetCombo -PreferredKey $targetKey
    $rbViewTrends.IsChecked = $true
    Set-Status -Message "Viewing historical trend for [$($Item.Platform)] $($Item.Name)." -Level 'Info'
}

function Invoke-HistoryCleanup {
    if (-not (Test-Path -LiteralPath $script:HistoryPath -PathType Leaf) -or $script:HistoryRecords.Count -eq 0) {
        Set-Status -Message 'History log is already empty.' -Level 'Info'
        return
    }

    $selModeItem = $cmbHistoryCleanupMode.SelectedItem
    if ($null -eq $selModeItem) { return }
    $modeTag = [string]$selModeItem.Tag
    $modeLabel = [string]$selModeItem.Content

    $beforeCount = $script:HistoryRecords.Count
    $confirmMsg = "Apply '$modeLabel' to ReleasePulse.history.csv?`n`nCurrent log contains $($beforeCount.ToString('N0')) row(s). This cannot be undone."
    $dialogRes = [System.Windows.MessageBox]::Show(
        $confirmMsg,
        'Confirm History Cleanup',
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($dialogRes -ne [System.Windows.MessageBoxResult]::Yes) {
        return
    }

    if ($modeTag -eq 'ALL') {
        Remove-Item -LiteralPath $script:HistoryPath -Force
        Reload-HistoryAndChart
        Update-HistoryStatsLabel
        Set-Status -Message "Cleared all $($beforeCount.ToString('N0')) historical snapshot row(s)." -Level 'Success'
        return
    }

    $keptRecords = New-Object 'System.Collections.Generic.List[PSObject]'

    if ($modeTag -eq 'DEDUPE') {
        $bySeries = @{}
        foreach ($rec in $script:HistoryRecords) {
            $k = "$($rec.Platform)|$($rec.Name)"
            if (-not $bySeries.ContainsKey($k)) {
                $bySeries[$k] = New-Object 'System.Collections.Generic.List[PSObject]'
            }
            $bySeries[$k].Add($rec)
        }

        foreach ($seriesList in $bySeries.Values) {
            $ordered = @($seriesList | Sort-Object -Property Timestamp)
            $n = $ordered.Count
            for ($i = 0; $i -lt $n; $i++) {
                if ($i -eq 0 -or $i -eq ($n - 1)) {
                    $keptRecords.Add($ordered[$i])
                    continue
                }
                $curr = $ordered[$i]
                $prev = $ordered[$i - 1]
                $next = $ordered[$i + 1]
                $changedFromPrev = ($curr.Downloads -ne $prev.Downloads) -or ($curr.Version -ne $prev.Version)
                $changedToNext   = ($curr.Downloads -ne $next.Downloads) -or ($curr.Version -ne $next.Version)
                if ($changedFromPrev -or $changedToNext) {
                    $keptRecords.Add($curr)
                }
            }
        }
    }
    else {
        $days = [int]$modeTag
        $cutoff = (Get-Date).AddDays(-$days)
        foreach ($rec in $script:HistoryRecords) {
            if ($rec.Timestamp -ge $cutoff) {
                $keptRecords.Add($rec)
            }
        }
    }

    $sortedKept = @($keptRecords | Sort-Object -Property Timestamp, Platform, Name)
    if ($sortedKept.Count -eq 0) {
        Remove-Item -LiteralPath $script:HistoryPath -Force
    }
    else {
        $csvRows = foreach ($r in $sortedKept) {
            [PSCustomObject]@{
                Timestamp = $r.TimestampText
                Platform  = $r.Platform
                Name      = $r.Name
                Version   = $r.Version
                Downloads = $r.Downloads
            }
        }
        $csvRows | Export-CsvCompat -Path $script:HistoryPath
    }

    $removedCount = $beforeCount - $sortedKept.Count
    Reload-HistoryAndChart
    Update-HistoryStatsLabel
    Set-Status -Message "History cleanup complete: removed $($removedCount.ToString('N0')) row(s), kept $($sortedKept.Count.ToString('N0'))." -Level 'Success'
}

function Render-TrendChart {
    $chartCanvas.Children.Clear()
    $chartHoverCard.Visibility = [System.Windows.Visibility]::Collapsed
    $script:PlottedPoints = New-Object 'System.Collections.Generic.List[PSObject]'
    $script:CrosshairLine = $null
    $script:HoverRing = $null

    $selTarget = $cmbTrendTarget.SelectedItem
    if ($null -eq $selTarget) {
        $chartEmptyText.Visibility = [System.Windows.Visibility]::Visible
        return
    }

    $targetKey = [string]$selTarget.Key
    $chartHeaderTitle.Text = "Download Growth - $($selTarget.Label)"

    # Date cutoff filter
    $now = Get-Date
    $cutoff = [datetime]::MinValue
    if ($rbRange7D.IsChecked)       { $cutoff = $now.AddDays(-7) }
    elseif ($rbRange30D.IsChecked)  { $cutoff = $now.AddDays(-30) }
    elseif ($rbRange90D.IsChecked)  { $cutoff = $now.AddDays(-90) }

    # Aggregate downloads per snapshot timestamp for selected scope
    $bucketMap = @{}
    foreach ($rec in $script:HistoryRecords) {
        if ($rec.Timestamp -lt $cutoff) { continue }

        $matchesScope = $false
        if ($targetKey -eq 'ALL') {
            $matchesScope = $true
        }
        elseif ($targetKey -eq 'PLATFORM|GitHub') {
            $matchesScope = ($rec.Platform -eq 'GitHub')
        }
        elseif ($targetKey -eq 'PLATFORM|PSGallery') {
            $matchesScope = ($rec.Platform -eq 'PSGallery')
        }
        elseif ($targetKey -like 'ITEM|*') {
            $parts = $targetKey -split '\|', 3
            if ($parts.Count -eq 3) {
                $matchesScope = ($rec.Platform -eq $parts[1] -and $rec.Name -eq $parts[2])
            }
        }

        if (-not $matchesScope) { continue }

        $tsKey = $rec.TimestampText
        if (-not $bucketMap.ContainsKey($tsKey)) {
            $bucketMap[$tsKey] = [PSCustomObject]@{
                TimestampText = $tsKey
                Timestamp     = $rec.Timestamp
                Downloads     = [long]0
            }
        }
        $bucketMap[$tsKey].Downloads += [long]$rec.Downloads
    }

    $orderedBuckets = @($bucketMap.Values | Sort-Object -Property Timestamp)
    $count = $orderedBuckets.Count

    $trendPointsValue.Text = $count.ToString('N0')
    if ($count -eq 0) {
        $trendStartValue.Text  = '--'
        $trendStartSub.Text    = 'No snapshots in selected range'
        $trendEndValue.Text    = '--'
        $trendEndSub.Text      = 'No snapshots in selected range'
        $trendGrowthValue.Text = '--'
        $trendGrowthSub.Text   = 'Run Refresh Data to log snapshots'
        $trendPointsSub.Text   = '0 snapshots matched'
        $chartEmptyText.Visibility = [System.Windows.Visibility]::Visible
        return
    }

    $chartEmptyText.Visibility = [System.Windows.Visibility]::Collapsed

    $firstBucket = $orderedBuckets[0]
    $lastBucket  = $orderedBuckets[$count - 1]
    $baseVal     = [long]$firstBucket.Downloads
    $endVal      = [long]$lastBucket.Downloads
    $netGrowth   = $endVal - $baseVal

    $trendStartValue.Text = $baseVal.ToString('N0')
    $trendStartSub.Text   = $firstBucket.Timestamp.ToString('yyyy-MM-dd HH:mm')
    $trendEndValue.Text   = $endVal.ToString('N0')
    $trendEndSub.Text     = $lastBucket.Timestamp.ToString('yyyy-MM-dd HH:mm')

    $pctText = if ($baseVal -gt 0) {
        $pct = [math]::Round(($netGrowth / [double]$baseVal) * 100.0, 1)
        if ($pct -ge 0) { "+$pct%" } else { "$pct%" }
    }
    else {
        'New baseline'
    }
    $trendGrowthValue.Text = if ($netGrowth -ge 0) { "+$($netGrowth.ToString('N0'))" } else { $netGrowth.ToString('N0') }
    $trendGrowthSub.Text   = "$pctText across period"

    $spanDays = [math]::Round(($lastBucket.Timestamp - $firstBucket.Timestamp).TotalDays, 1)
    $trendPointsSub.Text = if ($count -eq 1) {
        '1 snapshot (refresh later to see slope)'
    }
    else {
        "Spanning $spanDays day(s)"
    }

    # Build plotted series
    $isGainMode = [bool]$rbTrendGain.IsChecked
    $series = New-Object 'System.Collections.Generic.List[PSObject]'
    $prevRaw = $baseVal
    for ($i = 0; $i -lt $count; $i++) {
        $b = $orderedBuckets[$i]
        $raw = [long]$b.Downloads
        $plotVal = if ($isGainMode) { $raw - $baseVal } else { $raw }
        $stepDelta = if ($i -eq 0) { [long]0 } else { $raw - $prevRaw }
        $prevRaw = $raw

        $series.Add([PSCustomObject]@{
            Index         = $i
            Timestamp     = $b.Timestamp
            TimestampText = $b.TimestampText
            RawDownloads  = $raw
            PlotValue     = $plotVal
            StepDelta     = $stepDelta
            X             = 0.0
            Y             = 0.0
        })
    }

    $w = $chartCanvas.ActualWidth
    $h = $chartCanvas.ActualHeight
    if ($w -lt 140 -or $h -lt 110) {
        return
    }

    $padLeft   = 72.0
    $padRight  = 28.0
    $padTop    = 22.0
    $padBottom = 40.0
    $plotW     = $w - $padLeft - $padRight
    $plotH     = $h - $padTop - $padBottom

    # Compute Y-axis bounds safely
    $minVal = $series[0].PlotValue
    $maxVal = $series[0].PlotValue
    foreach ($pt in $series) {
        if ($pt.PlotValue -lt $minVal) { $minVal = $pt.PlotValue }
        if ($pt.PlotValue -gt $maxVal) { $maxVal = $pt.PlotValue }
    }

    if ($minVal -eq $maxVal) {
        if ($minVal -eq 0) {
            $yMin = [long]0
            $yMax = [long]10
        }
        else {
            $padVal = [long][Math]::Max(1, [Math]::Ceiling([Math]::Abs($minVal) * 0.1))
            $yMin = if ($isGainMode) { $minVal - $padVal } else { [long][Math]::Max(0, $minVal - $padVal) }
            $yMax = $maxVal + $padVal
        }
    }
    else {
        $spanY   = $maxVal - $minVal
        $marginY = [long][Math]::Max(1, [Math]::Ceiling($spanY * 0.12))
        $yMin    = if ($isGainMode) { $minVal - $marginY } else { [long][Math]::Max(0, $minVal - $marginY) }
        $yMax    = $maxVal + $marginY
    }

    # Draw 5 horizontal gridlines & Y-axis labels
    $gridSteps = 4
    for ($g = 0; $g -le $gridSteps; $g++) {
        $ratio = $g / [double]$gridSteps
        $yLine = $padTop + $plotH - ($ratio * $plotH)
        $valAtLine = [long][Math]::Round($yMin + ($ratio * ($yMax - $yMin)))

        $gridLine = New-Object System.Windows.Shapes.Line
        $gridLine.X1 = $padLeft
        $gridLine.X2 = $padLeft + $plotW
        $gridLine.Y1 = $yLine
        $gridLine.Y2 = $yLine
        $gridLine.Stroke = $themeMgr.BorderBrush
        $gridLine.StrokeThickness = 1
        $gridLine.Opacity = if ($g -eq 0) { 0.9 } else { 0.45 }
        [void]$chartCanvas.Children.Add($gridLine)

        $yLabel = New-Object System.Windows.Controls.TextBlock
        $prefix = if ($isGainMode -and $valAtLine -gt 0) { '+' } else { '' }
        $yLabel.Text = "$prefix$($valAtLine.ToString('N0'))"
        $yLabel.FontSize = 11
        $yLabel.Foreground = $themeMgr.MutedBrush
        $yLabel.Width = $padLeft - 12.0
        $yLabel.TextAlignment = [System.Windows.TextAlignment]::Right
        [System.Windows.Controls.Canvas]::SetLeft($yLabel, 2.0)
        [System.Windows.Controls.Canvas]::SetTop($yLabel, $yLine - 8.0)
        [void]$chartCanvas.Children.Add($yLabel)
    }

    # Compute (X, Y) coordinates for each snapshot point
    $t0 = $series[0].Timestamp
    $tEnd = $series[$series.Count - 1].Timestamp
    $totalSec = ($tEnd - $t0).TotalSeconds

    for ($i = 0; $i -lt $series.Count; $i++) {
        $pt = $series[$i]
        if ($series.Count -eq 1) {
            $pt.X = $padLeft + ($plotW / 2.0)
        }
        elseif ($totalSec -gt 0) {
            $xRatio = ($pt.Timestamp - $t0).TotalSeconds / $totalSec
            $pt.X = $padLeft + ($xRatio * $plotW)
        }
        else {
            $xRatio = $i / [double]($series.Count - 1)
            $pt.X = $padLeft + ($xRatio * $plotW)
        }

        $yRatio = ($pt.PlotValue - $yMin) / [double]($yMax - $yMin)
        $pt.Y = $padTop + $plotH - ($yRatio * $plotH)
    }

    # Draw gradient fill polygon & trend polyline when 2+ points exist
    if ($series.Count -ge 2) {
        $accentCol = $themeMgr.AccentBrush.Color
        $topCol = [System.Windows.Media.Color]::FromArgb(75, $accentCol.R, $accentCol.G, $accentCol.B)
        $botCol = [System.Windows.Media.Color]::FromArgb(0, $accentCol.R, $accentCol.G, $accentCol.B)
        $areaBrush = New-Object System.Windows.Media.LinearGradientBrush($topCol, $botCol, 90.0)
        $areaBrush.Freeze()

        $polyPoints = New-Object System.Windows.Media.PointCollection
        $areaPoints = New-Object System.Windows.Media.PointCollection

        $baseBottomY = $padTop + $plotH
        [void]$areaPoints.Add((New-Object System.Windows.Point($series[0].X, $baseBottomY)))

        foreach ($pt in $series) {
            $wp = New-Object System.Windows.Point($pt.X, $pt.Y)
            [void]$polyPoints.Add($wp)
            [void]$areaPoints.Add($wp)
        }

        [void]$areaPoints.Add((New-Object System.Windows.Point($series[$series.Count - 1].X, $baseBottomY)))

        $areaPoly = New-Object System.Windows.Shapes.Polygon
        $areaPoly.Points = $areaPoints
        $areaPoly.Fill = $areaBrush
        [void]$chartCanvas.Children.Add($areaPoly)

        $trendLine = New-Object System.Windows.Shapes.Polyline
        $trendLine.Points = $polyPoints
        $trendLine.Stroke = $themeMgr.AccentBrush
        $trendLine.StrokeThickness = 2.5
        $trendLine.StrokeLineJoin = [System.Windows.Media.PenLineJoin]::Round
        [void]$chartCanvas.Children.Add($trendLine)
    }

    # Draw X-axis date/time labels (up to 6 evenly spaced indices so labels never overlap)
    $dateFormat = if ($totalSec -le 259200) { 'MM-dd HH:mm' } else { 'yyyy-MM-dd' }
    $labelIndices = New-Object 'System.Collections.Generic.List[int]'
    if ($series.Count -le 6) {
        for ($i = 0; $i -lt $series.Count; $i++) { $labelIndices.Add($i) }
    }
    else {
        $step = ($series.Count - 1) / 5.0
        for ($k = 0; $k -le 5; $k++) {
            $idx = [int][Math]::Round($k * $step)
            if (-not $labelIndices.Contains($idx)) {
                $labelIndices.Add($idx)
            }
        }
    }

    foreach ($li in $labelIndices) {
        $pt = $series[$li]
        $xLabel = New-Object System.Windows.Controls.TextBlock
        $xLabel.Text = $pt.Timestamp.ToString($dateFormat)
        $xLabel.FontSize = 11
        $xLabel.Foreground = $themeMgr.MutedBrush
        $xLabel.Width = 84.0
        $xLabel.TextAlignment = [System.Windows.TextAlignment]::Center
        $leftPos = [Math]::Max(2.0, [Math]::Min($w - 86.0, $pt.X - 42.0))
        [System.Windows.Controls.Canvas]::SetLeft($xLabel, $leftPos)
        [System.Windows.Controls.Canvas]::SetTop($xLabel, $padTop + $plotH + 10.0)
        [void]$chartCanvas.Children.Add($xLabel)
    }

    # Draw snapshot point nodes (if <= 120 points so dense histories stay crisp)
    if ($series.Count -le 120) {
        $dotSize = if ($series.Count -eq 1) { 11.0 } elseif ($series.Count -le 35) { 8.0 } else { 6.0 }
        $halfDot = $dotSize / 2.0
        foreach ($pt in $series) {
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = $dotSize
            $dot.Height = $dotSize
            $dot.Fill = $themeMgr.AccentBrush
            $dot.Stroke = $themeMgr.SurfaceBrush
            $dot.StrokeThickness = 1.5
            [System.Windows.Controls.Canvas]::SetLeft($dot, $pt.X - $halfDot)
            [System.Windows.Controls.Canvas]::SetTop($dot, $pt.Y - $halfDot)
            [void]$chartCanvas.Children.Add($dot)
        }
    }

    # Create reusable hover crosshair & active ring on top layer
    $crossLine = New-Object System.Windows.Shapes.Line
    $crossLine.Y1 = $padTop
    $crossLine.Y2 = $padTop + $plotH
    $crossLine.Stroke = $themeMgr.MutedBrush
    $crossLine.StrokeThickness = 1
    $dashCol = New-Object System.Windows.Media.DoubleCollection
    [void]$dashCol.Add(4.0)
    [void]$dashCol.Add(3.0)
    $crossLine.StrokeDashArray = $dashCol
    $crossLine.Visibility = [System.Windows.Visibility]::Collapsed
    [void]$chartCanvas.Children.Add($crossLine)

    $ring = New-Object System.Windows.Shapes.Ellipse
    $ring.Width = 14
    $ring.Height = 14
    $ring.Fill = $themeMgr.AccentBrush
    $ring.Stroke = $themeMgr.TextBrush
    $ring.StrokeThickness = 2
    $ring.Visibility = [System.Windows.Visibility]::Collapsed
    [void]$chartCanvas.Children.Add($ring)

    $script:CrosshairLine = $crossLine
    $script:HoverRing     = $ring
    $script:PlottedPoints = $series
}

function Reload-HistoryAndChart {
    $script:HistoryRecords = Import-HistoryRecords -Path $script:HistoryPath
    Update-TrendTargetCombo
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
}

function Apply-ActiveTheme {
    $useDark = Resolve-UseDarkMode -Mode $script:CurrentThemeMode
    $themeMgr.Configure($useDark)

    foreach ($item in $script:AllItems) {
        if ($item.Platform -eq 'GitHub') {
            $item.PillBg = $themeMgr.GitHubPillBgBrush
            $item.PillFg = $themeMgr.GitHubPillFgBrush
        }
        else {
            $item.PillBg = $themeMgr.PsgPillBgBrush
            $item.PillFg = $themeMgr.PsgPillFgBrush
        }
    }
    if (@($script:AllItems).Count -gt 0) {
        $itemsGrid.Items.Refresh()
    }

    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }

    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($window)).Handle
    if ($hwnd -ne [IntPtr]::Zero) {
        [ReleasePulse.NativeMethods]::ApplyWindowChromeAttributes($hwnd, $useDark)
    }
}

function Update-DashboardView {
    $query = $txtSearch.Text.Trim()
    $txtSearchPlaceholder.Visibility = if ($query -eq '') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $btnClearSearch.Visibility       = if ($query -ne '') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }

    $sourceFilter = if ($rbSourceGitHub.IsChecked) { 'GitHub' } elseif ($rbSourcePsg.IsChecked) { 'PSGallery' } else { 'All' }

    # Use strongly typed List[PSObject] so PowerShell never unwraps a 1-item result into a scalar
    $filteredList = New-Object 'System.Collections.Generic.List[PSObject]'
    foreach ($item in $script:AllItems) {
        if ($sourceFilter -ne 'All' -and $item.Platform -ne $sourceFilter) { continue }
        if ($query -ne '') {
            $hit = ($item.Name -like "*$query*") -or
                   ($item.Kind -like "*$query*") -or
                   ($item.Version -like "*$query*")
            if (-not $hit) { continue }
        }
        $filteredList.Add($item)
    }

    $itemsGrid.ItemsSource = $filteredList

    $ghItems  = @($script:AllItems | Where-Object { $_.Platform -eq 'GitHub' })
    $psgItems = @($script:AllItems | Where-Object { $_.Platform -eq 'PSGallery' })

    $ghSum = [long]0
    foreach ($g in $ghItems) { $ghSum += [long]$g.Downloads }
    $psgSum = [long]0
    foreach ($p in $psgItems) { $psgSum += [long]$p.Downloads }
    $totalSum = $ghSum + $psgSum

    $totalDelta = [long]0
    foreach ($all in $script:AllItems) { $totalDelta += [long]$all.Delta }

    $kpiTotalValue.Text = $totalSum.ToString('N0')
    if ($totalDelta -gt 0) {
        $kpiTotalSub.Text = "+$($totalDelta.ToString('N0')) since previous snapshot"
    }
    else {
        $kpiTotalSub.Text = "Across $(@($script:AllItems).Count) tracked projects"
    }

    $ghLabel = if ([string]::IsNullOrWhiteSpace($script:Config.GitHubUsername)) { 'not set' } else { $script:Config.GitHubUsername }
    $kpiGitHubValue.Text = $ghSum.ToString('N0')
    $kpiGitHubSub.Text   = "$(@($ghItems).Count) repositories ($ghLabel)"

    $psgLabel = if ([string]::IsNullOrWhiteSpace($script:Config.PSGalleryUsername)) { 'not set' } else { $script:Config.PSGalleryUsername }
    $kpiPsgValue.Text = $psgSum.ToString('N0')
    $kpiPsgSub.Text   = "$(@($psgItems).Count) packages ($psgLabel)"

    if (@($script:AllItems).Count -gt 0) {
        $top = $script:AllItems | Sort-Object -Property Downloads -Descending | Select-Object -First 1
        $kpiTopValue.Text = $top.Name
        $kpiTopSub.Text   = "$($top.Downloads.ToString('N0')) downloads on $($top.Platform)"
    }
    else {
        $kpiTopValue.Text = '--'
        $kpiTopSub.Text   = 'No matching items'
    }
}

# ---------------------------------------------------------------------------
# Background Runspace Telemetry Worker (Keeps UI Responsive)
# ---------------------------------------------------------------------------

function Start-TelemetryRefresh {
    if ($null -ne $script:ActiveJob) {
        return
    }

    if ([string]::IsNullOrWhiteSpace($script:Config.GitHubUsername) -and [string]::IsNullOrWhiteSpace($script:Config.PSGalleryUsername)) {
        Set-Status -Message 'Enter a GitHub and/or PowerShell Gallery username in Settings first.' -Level 'Info'
        Show-SettingsModal
        return
    }

    $btnRefresh.IsEnabled = $false
    Set-Status -Message 'Querying GitHub Releases and PowerShell Gallery APIs...' -Level 'Info'

    $syncHash = [hashtable]::Synchronized(@{
        Status    = 'Starting background fetch...'
        RateLimit = 'GitHub API: --'
        Items     = @()
        Error     = $null
        Done      = $false
    })

    $workerScript = {
        param($Cfg, $PrevMap, $Sync)

        try {
            [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        }
        catch {}

        $getHeaderValue = {
            param($Headers, [string]$Name)
            if ($null -eq $Headers) { return $null }
            try {
                $val = $Headers[$Name]
                if ($val -is [System.Array]) { return ($val -join ',') }
                return [string]$val
            }
            catch {
                return $null
            }
        }

        $convertGalleryFeed = {
            param([string]$XmlContent)
            $parsed = New-Object 'System.Collections.Generic.List[PSObject]'
            if ([string]::IsNullOrWhiteSpace($XmlContent)) { return @() }

            [xml]$feedXml = $XmlContent
            $ns = New-Object System.Xml.XmlNamespaceManager($feedXml.NameTable)
            $ns.AddNamespace('atom', 'http://www.w3.org/2005/Atom')
            $ns.AddNamespace('m', 'http://schemas.microsoft.com/ado/2007/08/dataservices/metadata')
            $ns.AddNamespace('d', 'http://schemas.microsoft.com/ado/2007/08/dataservices')

            $entries = $feedXml.SelectNodes('//atom:entry', $ns)
            if ($null -eq $entries) { return @() }

            foreach ($entry in $entries) {
                $props = $entry.SelectSingleNode('m:properties', $ns)
                if ($null -eq $props) { continue }

                $getVal = {
                    param([string]$Tag)
                    $n = $props.SelectSingleNode("d:$Tag", $ns)
                    if ($null -ne $n) { return [string]$n.InnerText }
                    return ''
                }

                $idVal = & $getVal 'Id'
                if ([string]::IsNullOrWhiteSpace($idVal)) {
                    $titleNode = $entry.SelectSingleNode('atom:title', $ns)
                    if ($null -ne $titleNode) { $idVal = [string]$titleNode.InnerText }
                }
                if ([string]::IsNullOrWhiteSpace($idVal)) { continue }

                $verVal     = & $getVal 'Version'
                $authorsVal = & $getVal 'Authors'
                $ownersVal  = & $getVal 'Owners'
                $tagsVal    = & $getVal 'Tags'
                $pubVal     = & $getVal 'Published'
                $dlRaw      = & $getVal 'DownloadCount'
                $verDlRaw   = & $getVal 'VersionDownloadCount'
                $isLatest   = & $getVal 'IsLatestVersion'
                $urlVal     = & $getVal 'GalleryDetailsUrl'

                $dlNum    = if ($dlRaw) { [long]$dlRaw } else { [long]0 }
                $verDlNum = if ($verDlRaw) { [long]$verDlRaw } else { [long]0 }

                if ([string]::IsNullOrWhiteSpace($urlVal)) {
                    $urlVal = "https://www.powershellgallery.com/packages/$idVal/$verVal"
                }

                $kindVal = if ($tagsVal -match '\bPSScript\b') { 'PSScript' } else { 'PSModule' }
                $pubDate = if ($pubVal) { ([datetime]$pubVal).ToString('yyyy-MM-dd') } else { '' }

                $parsed.Add([PSCustomObject]@{
                    Id               = $idVal
                    Version          = $verVal
                    Authors          = $authorsVal
                    Owners           = $ownersVal
                    Tags             = $tagsVal
                    Kind             = $kindVal
                    Published        = $pubDate
                    Downloads        = $dlNum
                    VersionDownloads = $verDlNum
                    IsLatestVersion  = ($isLatest -eq 'true')
                    Url              = $urlVal
                })
            }

            return @($parsed)
        }

        $results = New-Object 'System.Collections.Generic.List[PSObject]'

        # --- PART A: GITHUB RELEASES ---
        if (-not [string]::IsNullOrWhiteSpace($Cfg.GitHubUsername)) {
            $ghUser = $Cfg.GitHubUsername.Trim()
            $Sync.Status = "Fetching GitHub repositories for $ghUser..."

            $ghHeaders = @{
                'Accept'               = 'application/vnd.github+json'
                'User-Agent'           = 'ReleasePulse-PowerShell-Tracker'
                'X-GitHub-Api-Version' = '2022-11-28'
            }
            if (-not [string]::IsNullOrWhiteSpace($Cfg.GitHubToken)) {
                $ghHeaders['Authorization'] = "Bearer $($Cfg.GitHubToken.Trim())"
            }

            try {
                $repos = New-Object 'System.Collections.Generic.List[PSObject]'
                $nextUrl = "https://api.github.com/users/$ghUser/repos?per_page=100&type=owner"

                while ($nextUrl) {
                    $resp = Invoke-WebRequest -Uri $nextUrl -Headers $ghHeaders -UseBasicParsing -TimeoutSec 25
                    $rem = & $getHeaderValue $resp.Headers 'X-RateLimit-Remaining'
                    $lim = & $getHeaderValue $resp.Headers 'X-RateLimit-Limit'
                    if ($rem -and $lim) {
                        $Sync.RateLimit = "GitHub API: $rem/$lim remaining"
                    }

                    $pageRepos = $resp.Content | ConvertFrom-Json
                    if ($null -ne $pageRepos) {
                        foreach ($r in @($pageRepos)) {
                            $repos.Add($r)
                        }
                    }

                    $linkHeader = & $getHeaderValue $resp.Headers 'Link'
                    if ($linkHeader -and $linkHeader -match '<([^>]+)>;\s*rel="next"') {
                        $nextUrl = $Matches[1]
                    }
                    else {
                        $nextUrl = $null
                    }
                }

                $idx = 0
                foreach ($repo in $repos) {
                    $idx++
                    if ($repo.fork) { continue }
                    $Sync.Status = "Checking GitHub releases ($idx/$($repos.Count)): $($repo.name)..."

                    $relUrl = "https://api.github.com/repos/$ghUser/$($repo.name)/releases?per_page=100"
                    $relResp = Invoke-WebRequest -Uri $relUrl -Headers $ghHeaders -UseBasicParsing -TimeoutSec 25
                    $rem = & $getHeaderValue $relResp.Headers 'X-RateLimit-Remaining'
                    $lim = & $getHeaderValue $relResp.Headers 'X-RateLimit-Limit'
                    if ($rem -and $lim) {
                        $Sync.RateLimit = "GitHub API: $rem/$lim remaining"
                    }

                    $parsedReleases = $relResp.Content | ConvertFrom-Json
                    $releases = if ($null -ne $parsedReleases) { @($parsedReleases) } else { @() }
                    $repoDownloads = [long]0
                    $breakdown = New-Object 'System.Collections.Generic.List[PSObject]'

                    foreach ($rel in $releases) {
                        $pubDate = ''
                        if ($rel.published_at) {
                            $pubDate = ([datetime]$rel.published_at).ToString('yyyy-MM-dd')
                        }
                        if ($null -ne $rel.assets) {
                            foreach ($asset in @($rel.assets)) {
                                if ($null -eq $asset) { continue }
                                $cnt = [long]$asset.download_count
                                $repoDownloads += $cnt
                                $sizeKb = [math]::Round(($asset.size / 1KB), 1)
                                $breakdown.Add([PSCustomObject]@{
                                    Tag       = $rel.tag_name
                                    AssetName = $asset.name
                                    SizeText  = "$sizeKb KB"
                                    Published = $pubDate
                                    Count     = $cnt
                                })
                            }
                        }
                    }

                    if (-not $Cfg.IncludeZeroDownloadRepos -and $repoDownloads -eq 0) {
                        continue
                    }

                    $latestTag = 'No releases'
                    if ($releases.Count -gt 0 -and $releases[0].tag_name) {
                        $latestTag = $releases[0].tag_name
                    }

                    $updatedStr = ''
                    if ($releases.Count -gt 0 -and $releases[0].published_at) {
                        $updatedStr = ([datetime]$releases[0].published_at).ToString('yyyy-MM-dd')
                    }
                    elseif ($repo.pushed_at) {
                        $updatedStr = ([datetime]$repo.pushed_at).ToString('yyyy-MM-dd')
                    }

                    $key = "GitHub|$($repo.name)"
                    $prevVal = if ($PrevMap.ContainsKey($key)) { [long]$PrevMap[$key] } else { $repoDownloads }
                    $delta = $repoDownloads - $prevVal

                    $results.Add([PSCustomObject]@{
                        Platform     = 'GitHub'
                        Name         = $repo.name
                        Kind         = 'Release Assets'
                        Version      = $latestTag
                        SubCountText = "$($releases.Count) release(s)"
                        Downloads    = [long]$repoDownloads
                        Delta        = [long]$delta
                        DeltaDisplay = if ($delta -gt 0) { "+$($delta.ToString('N0'))" } else { '--' }
                        LastUpdated  = $updatedStr
                        Url          = $repo.html_url
                        Breakdown    = $breakdown
                    })
                }
            }
            catch {
                $Sync.Error = "GitHub API error: $($_.Exception.Message)"
            }
        }

        # --- PART B: POWERSHELL GALLERY (ODATA V2) ---
        if (-not [string]::IsNullOrWhiteSpace($Cfg.PSGalleryUsername)) {
            $psgUser  = $Cfg.PSGalleryUsername.Trim()
            $safeUser = $psgUser.ToLowerInvariant().Replace("'", "''")
            $pattern  = [regex]::Escape($psgUser)
            $Sync.Status = "Querying PowerShell Gallery packages for $psgUser..."

            try {
                $byId = @{}

                $filter = [System.Uri]::EscapeDataString("IsLatestVersion eq true and substringof('$safeUser', tolower(Authors))")
                $order  = [System.Uri]::EscapeDataString('DownloadCount desc')
                $uri    = "https://www.powershellgallery.com/api/v2/Packages()?`$filter=$filter&`$orderby=$order&`$top=100"
                $resp   = Invoke-WebRequest -Uri $uri -UseBasicParsing -TimeoutSec 25
                foreach ($pkg in @(& $convertGalleryFeed $resp.Content)) {
                    if ($null -ne $pkg -and -not [string]::IsNullOrWhiteSpace($pkg.Id)) {
                        $byId[$pkg.Id] = $pkg
                    }
                }

                try {
                    $searchTerm = [System.Uri]::EscapeDataString("'$safeUser'")
                    $searchUri  = "https://www.powershellgallery.com/api/v2/Search()?`$filter=IsLatestVersion&searchTerm=$searchTerm&targetFramework=''&includePrerelease=false&`$top=100"
                    $searchResp = Invoke-WebRequest -Uri $searchUri -UseBasicParsing -TimeoutSec 25
                    foreach ($pkg in @(& $convertGalleryFeed $searchResp.Content)) {
                        if ($null -ne $pkg -and -not $byId.ContainsKey($pkg.Id) -and (($pkg.Owners -match $pattern) -or ($pkg.Authors -match $pattern))) {
                            $byId[$pkg.Id] = $pkg
                        }
                    }
                }
                catch {
                    # Primary feed already succeeded; ignore optional Search() hiccups
                }

                $pkgList = @($byId.Values)
                $pIdx = 0
                foreach ($pkg in $pkgList) {
                    $pIdx++
                    $Sync.Status = "Fetching PSGallery version metrics ($pIdx/$($pkgList.Count)): $($pkg.Id)..."

                    $psgBreakdown = New-Object 'System.Collections.Generic.List[PSObject]'
                    try {
                        $escapedId = [System.Uri]::EscapeDataString("'$($pkg.Id)'")
                        $verUri    = "https://www.powershellgallery.com/api/v2/FindPackagesById()?id=$escapedId"
                        $verResp   = Invoke-WebRequest -Uri $verUri -UseBasicParsing -TimeoutSec 25
                        $allVers   = @(& $convertGalleryFeed $verResp.Content)

                        if ($allVers.Count -gt 0) {
                            $sumVerDl = [long]0
                            $maxTotDl = [long]$pkg.Downloads
                            foreach ($v in $allVers) {
                                $sumVerDl += [long]$v.VersionDownloads
                                if ([long]$v.Downloads -gt $maxTotDl) {
                                    $maxTotDl = [long]$v.Downloads
                                }
                                if ($v.IsLatestVersion) {
                                    $pkg.Version          = $v.Version
                                    $pkg.VersionDownloads = [long]$v.VersionDownloads
                                    $pkg.Published        = $v.Published
                                    $pkg.Url              = $v.Url
                                }
                            }
                            $pkg.Downloads = [Math]::Max($sumVerDl, $maxTotDl)

                            $sortedVers = @($allVers | Sort-Object -Property Published -Descending)
                            foreach ($v in $sortedVers) {
                                $verLabel = if ($v.IsLatestVersion) { "v$($v.Version) (Latest)" } else { "v$($v.Version)" }
                                $psgBreakdown.Add([PSCustomObject]@{
                                    Tag       = $verLabel
                                    AssetName = "$($pkg.Id) ($($v.Kind))"
                                    SizeText  = if ($v.Owners) { "Owners: $($v.Owners)" } else { $v.Kind }
                                    Published = $v.Published
                                    Count     = [long]$v.VersionDownloads
                                })
                            }
                        }
                    }
                    catch {
                        # Fall back to summary row if FindPackagesById() times out
                    }

                    if ($psgBreakdown.Count -eq 0) {
                        $psgBreakdown.Add([PSCustomObject]@{
                            Tag       = "v$($pkg.Version)"
                            AssetName = "Latest Version Downloads ($($pkg.Id))"
                            SizeText  = $pkg.Kind
                            Published = $pkg.Published
                            Count     = [long]$pkg.VersionDownloads
                        })
                    }

                    $key = "PSGallery|$($pkg.Id)"
                    $prevVal = if ($PrevMap.ContainsKey($key)) { [long]$PrevMap[$key] } else { [long]$pkg.Downloads }
                    $delta = [long]$pkg.Downloads - $prevVal

                    $results.Add([PSCustomObject]@{
                        Platform     = 'PSGallery'
                        Name         = $pkg.Id
                        Kind         = $pkg.Kind
                        Version      = "v$($pkg.Version)"
                        SubCountText = "v$($pkg.Version) : $($pkg.VersionDownloads.ToString('N0'))"
                        Downloads    = [long]$pkg.Downloads
                        Delta        = [long]$delta
                        DeltaDisplay = if ($delta -gt 0) { "+$($delta.ToString('N0'))" } else { '--' }
                        LastUpdated  = $pkg.Published
                        Url          = $pkg.Url
                        Breakdown    = $psgBreakdown
                    })
                }
            }
            catch {
                if ($Sync.Error) {
                    $Sync.Error += " | PSGallery API error: $($_.Exception.Message)"
                }
                else {
                    $Sync.Error = "PSGallery API error: $($_.Exception.Message)"
                }
            }
        }

        $Sync.Items = @($results | Sort-Object -Property Downloads -Descending)
        $Sync.Done = $true
    }

    $prevSnapshot = Get-PreviousSnapshotMap -Path $script:HistoryPath
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.Open()

    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($workerScript).AddArgument($script:Config).AddArgument($prevSnapshot).AddArgument($syncHash)

    $handle = $ps.BeginInvoke()
    $script:ActiveJob = [PSCustomObject]@{
        PowerShell = $ps
        Runspace   = $rs
        Handle     = $handle
        Sync       = $syncHash
    }
    $script:PollTimer.Start()
}

$script:PollTimer.Add_Tick({
    if ($null -eq $script:ActiveJob) {
        $script:PollTimer.Stop()
        return
    }

    $sync = $script:ActiveJob.Sync
    $txtStatus.Text    = $sync.Status
    $txtRateLimit.Text = $sync.RateLimit

    if ($sync.Done -or $script:ActiveJob.Handle.IsCompleted) {
        $script:PollTimer.Stop()
        try {
            [void]$script:ActiveJob.PowerShell.EndInvoke($script:ActiveJob.Handle)
        }
        catch {}
        $script:ActiveJob.PowerShell.Dispose()
        $script:ActiveJob.Runspace.Close()
        $script:ActiveJob.Runspace.Dispose()
        $script:ActiveJob = $null

        foreach ($item in @($sync.Items)) {
            if ($item.Platform -eq 'GitHub') {
                $item | Add-Member -NotePropertyName 'PillBg' -NotePropertyValue $themeMgr.GitHubPillBgBrush -Force
                $item | Add-Member -NotePropertyName 'PillFg' -NotePropertyValue $themeMgr.GitHubPillFgBrush -Force
            }
            else {
                $item | Add-Member -NotePropertyName 'PillBg' -NotePropertyValue $themeMgr.PsgPillBgBrush -Force
                $item | Add-Member -NotePropertyName 'PillFg' -NotePropertyValue $themeMgr.PsgPillFgBrush -Force
            }
        }

        $script:AllItems = @($sync.Items)
        if ($script:Config.SaveHistorySnapshots -and @($script:AllItems).Count -gt 0) {
            Save-SnapshotHistory -Items $script:AllItems -Path $script:HistoryPath
        }

        Reload-HistoryAndChart
        Update-DashboardView

        $btnRefresh.IsEnabled = $true
        $txtLastSync.Text = "Last sync: $((Get-Date).ToString('HH:mm:ss'))"

        $activeSources = New-Object 'System.Collections.Generic.List[string]'
        if (-not [string]::IsNullOrWhiteSpace($script:Config.GitHubUsername)) {
            $activeSources.Add("GitHub ($($script:Config.GitHubUsername))")
        }
        if (-not [string]::IsNullOrWhiteSpace($script:Config.PSGalleryUsername)) {
            $activeSources.Add("PSGallery ($($script:Config.PSGalleryUsername))")
        }
        if ($activeSources.Count -gt 0) {
            $txtSubtitle.Text = "Tracking $($activeSources -join ' & ')"
        }

        if ($sync.Error) {
            Set-Status -Message $sync.Error -Level 'Error'
        }
        else {
            Set-Status -Message "Loaded $(@($script:AllItems).Count) projects across GitHub and PowerShell Gallery." -Level 'Success'
        }
    }
})

# ---------------------------------------------------------------------------
# Event Wiring
# ---------------------------------------------------------------------------

Reload-HistoryAndChart
Apply-ActiveTheme

$window.Add_SourceInitialized({
    Apply-ActiveTheme
    if ($HideConsole) {
        [ReleasePulse.NativeMethods]::HideConsoleWindow()
    }
})

$prefHandler = [Microsoft.Win32.UserPreferenceChangedEventHandler]{
    param($sender, $e)
    if ($script:CurrentThemeMode -eq 'Auto') {
        $window.Dispatcher.Invoke([Action]{
            Apply-ActiveTheme
        })
    }
}
[Microsoft.Win32.SystemEvents]::add_UserPreferenceChanged($prefHandler)

switch ($script:CurrentThemeMode) {
    'Dark'  { $rbThemeDark.IsChecked = $true }
    'Light' { $rbThemeLight.IsChecked = $true }
    default { $rbThemeAuto.IsChecked = $true }
}

$rbThemeAuto.Add_Checked({
    $script:CurrentThemeMode = 'Auto'
    $script:Config.Theme = 'Auto'
    Export-AppConfig -ConfigObj $script:Config -Path $ConfigPath
    Apply-ActiveTheme
})
$rbThemeDark.Add_Checked({
    $script:CurrentThemeMode = 'Dark'
    $script:Config.Theme = 'Dark'
    Export-AppConfig -ConfigObj $script:Config -Path $ConfigPath
    Apply-ActiveTheme
})
$rbThemeLight.Add_Checked({
    $script:CurrentThemeMode = 'Light'
    $script:Config.Theme = 'Light'
    Export-AppConfig -ConfigObj $script:Config -Path $ConfigPath
    Apply-ActiveTheme
})

# View Switcher Events
$rbViewDashboard.Add_Checked({
    $viewDashboard.Visibility      = [System.Windows.Visibility]::Visible
    $dashboardFilterBar.Visibility = [System.Windows.Visibility]::Visible
    $viewTrends.Visibility         = [System.Windows.Visibility]::Collapsed
    $trendFilterBar.Visibility     = [System.Windows.Visibility]::Collapsed
})

$rbViewTrends.Add_Checked({
    $viewDashboard.Visibility      = [System.Windows.Visibility]::Collapsed
    $dashboardFilterBar.Visibility = [System.Windows.Visibility]::Collapsed
    $viewTrends.Visibility         = [System.Windows.Visibility]::Visible
    $trendFilterBar.Visibility     = [System.Windows.Visibility]::Visible

    $window.Dispatcher.BeginInvoke(
        [System.Windows.Threading.DispatcherPriority]::Loaded,
        [Action]{ Render-TrendChart }
    ) | Out-Null
})

# Trend Chart Filter & Hover Events
$cmbTrendTarget.Add_SelectionChanged({
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
})
$rbTrendCumulative.Add_Checked({
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
})
$rbTrendGain.Add_Checked({
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
})
$rbRange7D.Add_Checked({
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
})
$rbRange30D.Add_Checked({
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
})
$rbRange90D.Add_Checked({
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
})
$rbRangeAll.Add_Checked({
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
})
$btnReloadHistory.Add_Click({
    Reload-HistoryAndChart
    Set-Status -Message "Reloaded $($script:HistoryRecords.Count) snapshot record(s) from ReleasePulse.history.csv." -Level 'Info'
})

$chartCanvas.Add_SizeChanged({
    if ($viewTrends.Visibility -eq [System.Windows.Visibility]::Visible) {
        Render-TrendChart
    }
})

$chartCanvas.Add_MouseMove({
    param($sender, $e)
    if ($null -eq $script:PlottedPoints -or $script:PlottedPoints.Count -eq 0) {
        return
    }

    $pos = $e.GetPosition($chartCanvas)
    $nearest = $null
    $bestDist = [double]::MaxValue
    foreach ($pt in $script:PlottedPoints) {
        $d = [Math]::Abs($pt.X - $pos.X)
        if ($d -lt $bestDist) {
            $bestDist = $d
            $nearest = $pt
        }
    }

    if ($null -eq $nearest -or $bestDist -gt 80.0) {
        if ($null -ne $script:CrosshairLine) { $script:CrosshairLine.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($null -ne $script:HoverRing)     { $script:HoverRing.Visibility     = [System.Windows.Visibility]::Collapsed }
        $chartHoverCard.Visibility = [System.Windows.Visibility]::Collapsed
        return
    }

    if ($null -ne $script:CrosshairLine) {
        $script:CrosshairLine.X1 = $nearest.X
        $script:CrosshairLine.X2 = $nearest.X
        $script:CrosshairLine.Visibility = [System.Windows.Visibility]::Visible
    }

    if ($null -ne $script:HoverRing) {
        [System.Windows.Controls.Canvas]::SetLeft($script:HoverRing, $nearest.X - 7.0)
        [System.Windows.Controls.Canvas]::SetTop($script:HoverRing, $nearest.Y - 7.0)
        $script:HoverRing.Visibility = [System.Windows.Visibility]::Visible
    }

    $hoverTimeText.Text  = $nearest.TimestampText
    $hoverValueText.Text = "Total: $($nearest.RawDownloads.ToString('N0'))"
    $hoverDeltaText.Text = if ($nearest.Index -eq 0) {
        'Baseline snapshot'
    }
    elseif ($nearest.StepDelta -gt 0) {
        "+$($nearest.StepDelta.ToString('N0')) since previous snapshot"
    }
    elseif ($nearest.StepDelta -lt 0) {
        "$($nearest.StepDelta.ToString('N0')) since previous snapshot"
    }
    else {
        '+0 since previous snapshot'
    }

    $chartHoverCard.Visibility = [System.Windows.Visibility]::Visible
    $chartHoverCard.UpdateLayout()

    $cardW = if ($chartHoverCard.ActualWidth -gt 0) { $chartHoverCard.ActualWidth } else { 190.0 }
    $cardH = if ($chartHoverCard.ActualHeight -gt 0) { $chartHoverCard.ActualHeight } else { 68.0 }

    $leftMargin = $nearest.X + 14.0
    if (($leftMargin + $cardW) -gt ($chartCanvas.ActualWidth - 8.0)) {
        $leftMargin = [Math]::Max(8.0, $nearest.X - $cardW - 14.0)
    }

    $topMargin = [Math]::Max(8.0, [Math]::Min($chartCanvas.ActualHeight - $cardH - 8.0, $nearest.Y - ($cardH / 2.0)))
    $chartHoverCard.Margin = New-Object System.Windows.Thickness($leftMargin, $topMargin, 0, 0)
})

$chartCanvas.Add_MouseLeave({
    if ($null -ne $script:CrosshairLine) { $script:CrosshairLine.Visibility = [System.Windows.Visibility]::Collapsed }
    if ($null -ne $script:HoverRing)     { $script:HoverRing.Visibility     = [System.Windows.Visibility]::Collapsed }
    $chartHoverCard.Visibility = [System.Windows.Visibility]::Collapsed
})

# Dashboard Events
$btnRefresh.Add_Click({ Start-TelemetryRefresh })
$txtSearch.Add_TextChanged({ Update-DashboardView })
$rbSourceAll.Add_Checked({ Update-DashboardView })
$rbSourceGitHub.Add_Checked({ Update-DashboardView })
$rbSourcePsg.Add_Checked({ Update-DashboardView })

$btnClearSearch.Add_Click({
    $txtSearch.Text = ''
    $txtSearch.Focus()
})

# Select row under cursor on right-click so ContextMenu always targets the clicked row
$itemsGrid.Add_PreviewMouseRightButtonDown({
    param($sender, $e)
    $dep = $e.OriginalSource -as [System.Windows.DependencyObject]
    while ($null -ne $dep -and -not ($dep -is [System.Windows.Controls.DataGridRow])) {
        $dep = [System.Windows.Media.VisualTreeHelper]::GetParent($dep)
    }
    if ($dep -is [System.Windows.Controls.DataGridRow]) {
        $itemsGrid.SelectedItem = $dep.Item
    }
})

$gridContextMenu.Add_Opened({
    $hasSel = ($null -ne $itemsGrid.SelectedItem)
    $ctxViewTrend.IsEnabled = $hasSel
    $ctxOpenWeb.IsEnabled   = ($hasSel -and -not [string]::IsNullOrWhiteSpace($itemsGrid.SelectedItem.Url))
    $ctxCopyUrl.IsEnabled   = ($hasSel -and -not [string]::IsNullOrWhiteSpace($itemsGrid.SelectedItem.Url))
})

$ctxViewTrend.Add_Click({
    if ($null -ne $itemsGrid.SelectedItem) {
        Show-ItemTrendChart -Item $itemsGrid.SelectedItem
    }
})

$ctxOpenWeb.Add_Click({
    if ($null -ne $itemsGrid.SelectedItem -and $itemsGrid.SelectedItem.Url) {
        Start-Process $itemsGrid.SelectedItem.Url
    }
})

$ctxCopyUrl.Add_Click({
    if ($null -ne $itemsGrid.SelectedItem -and $itemsGrid.SelectedItem.Url) {
        [System.Windows.Clipboard]::SetText($itemsGrid.SelectedItem.Url)
        Set-Status -Message "Copied URL to clipboard: $($itemsGrid.SelectedItem.Url)" -Level 'Info'
    }
})

$itemsGrid.Add_SelectionChanged({
    $sel = $itemsGrid.SelectedItem
    $script:SelectedItem = $sel
    if ($null -eq $sel) {
        $detailHeaderTitle.Text = 'Asset & Version Breakdown'
        $detailHeaderSub.Text   = '  -  Select any row above to inspect individual release assets or package versions'
        $detailEmptyText.Visibility = [System.Windows.Visibility]::Visible
        $detailBreakdownList.Visibility = [System.Windows.Visibility]::Collapsed
        $btnViewItemTrend.IsEnabled = $false
        $btnOpenWeb.IsEnabled = $false
        $btnCopyUrl.IsEnabled = $false
        return
    }

    $detailHeaderTitle.Text = "$($sel.Name) ($($sel.Platform))"
    $detailHeaderSub.Text   = "  -  $($sel.Downloads.ToString('N0')) total downloads  -  $($sel.Url)"
    $btnViewItemTrend.IsEnabled = $true
    $btnOpenWeb.IsEnabled = $true
    $btnCopyUrl.IsEnabled = $true

    # Build a strongly typed List[PSObject] so PowerShell never unwraps a 1-item collection into a scalar object
    $breakdownList = New-Object 'System.Collections.Generic.List[PSObject]'
    if ($null -ne $sel.Breakdown) {
        foreach ($entry in @($sel.Breakdown)) {
            if ($null -ne $entry) {
                $breakdownList.Add($entry)
            }
        }
    }

    if ($breakdownList.Count -gt 0) {
        $detailEmptyText.Visibility = [System.Windows.Visibility]::Collapsed
        $detailBreakdownList.Visibility = [System.Windows.Visibility]::Visible
        $detailBreakdownList.ItemsSource = $breakdownList
    }
    else {
        $detailBreakdownList.Visibility = [System.Windows.Visibility]::Collapsed
        $detailEmptyText.Text = 'No attached release assets found on this repository (GitHub only tracks uploaded release assets, not automatic source archives).'
        $detailEmptyText.Visibility = [System.Windows.Visibility]::Visible
    }
})

$itemsGrid.Add_MouseDoubleClick({
    if ($script:SelectedItem -and $script:SelectedItem.Url) {
        Start-Process $script:SelectedItem.Url
    }
})

$btnViewItemTrend.Add_Click({
    if ($null -ne $script:SelectedItem) {
        Show-ItemTrendChart -Item $script:SelectedItem
    }
})

$btnOpenWeb.Add_Click({
    if ($script:SelectedItem -and $script:SelectedItem.Url) {
        Start-Process $script:SelectedItem.Url
    }
})

$btnCopyUrl.Add_Click({
    if ($script:SelectedItem -and $script:SelectedItem.Url) {
        [System.Windows.Clipboard]::SetText($script:SelectedItem.Url)
        Set-Status -Message "Copied URL to clipboard: $($script:SelectedItem.Url)" -Level 'Info'
    }
})

$btnExportCsv.Add_Click({
    if (@($script:AllItems).Count -eq 0) {
        Set-Status -Message 'Nothing to export yet - click Refresh Data first.' -Level 'Error'
        return
    }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = 'CSV Files (*.csv)|*.csv'
    $dlg.FileName = "ReleasePulse_Export_$((Get-Date).ToString('yyyyMMdd_HHmm')).csv"
    if ($dlg.ShowDialog()) {
        $script:AllItems |
            Select-Object Platform, Name, Kind, Version, Downloads, Delta, LastUpdated, Url |
            Export-CsvCompat -Path $dlg.FileName
        Set-Status -Message "Exported $(@($script:AllItems).Count) rows to $($dlg.FileName)" -Level 'Success'
    }
})

# Settings Modal & History Cleanup Handlers
$btnSettings.Add_Click({
    Show-SettingsModal
})

$btnPruneHistory.Add_Click({
    Invoke-HistoryCleanup
})

$btnOpenDataFolder.Add_Click({
    Start-Process 'explorer.exe' -ArgumentList $script:AppDataDir
})

$btnSettingsCancel.Add_Click({
    $settingsOverlay.Visibility = [System.Windows.Visibility]::Collapsed
})

$btnSettingsSave.Add_Click({
    $script:Config.GitHubUsername           = $cfgGitHubUserBox.Text.Trim()
    $script:Config.PSGalleryUsername        = $cfgPsgUserBox.Text.Trim()
    $script:Config.GitHubToken              = $cfgGitHubTokenBox.Text.Trim()
    $script:Config.SaveHistorySnapshots     = [bool]$cfgSaveHistoryCheck.IsChecked
    $script:Config.IncludeZeroDownloadRepos = [bool]$cfgIncludeZeroCheck.IsChecked

    Export-AppConfig -ConfigObj $script:Config -Path $ConfigPath
    $settingsOverlay.Visibility = [System.Windows.Visibility]::Collapsed
    Start-TelemetryRefresh
})

$window.Add_Closed({
    [Microsoft.Win32.SystemEvents]::remove_UserPreferenceChanged($prefHandler)
    $script:PollTimer.Stop()
    if ($null -ne $script:ActiveJob) {
        try {
            $script:ActiveJob.PowerShell.Stop()
            $script:ActiveJob.PowerShell.Dispose()
            $script:ActiveJob.Runspace.Close()
            $script:ActiveJob.Runspace.Dispose()
        }
        catch {}
    }
})

$window.Add_ContentRendered({
    if ([string]::IsNullOrWhiteSpace($script:Config.GitHubUsername) -and [string]::IsNullOrWhiteSpace($script:Config.PSGalleryUsername)) {
        Set-Status -Message 'Welcome! Enter your GitHub and/or PowerShell Gallery username in Settings.' -Level 'Info'
        Show-SettingsModal
        $cfgGitHubUserBox.Focus()
    }
    elseif ($script:Config.AutoRefreshOnStartup) {
        Start-TelemetryRefresh
    }
})

[void]$window.ShowDialog()

