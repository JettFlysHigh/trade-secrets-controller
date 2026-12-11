# Trade Secrets Control - the companion window (desktop shortcut "Trade Secrets Control", created by install.ps1).
# Not needed for the automation itself: the scheduled task does the work. This window shows what is happening and
# lets you start, stop, pause and configure it. WPF, built into Windows; no other dependencies.
#
# Start/Stop run ts-scheduler.ps1 -Action ... in a separate hidden process, under the same operation lock as the
# scheduler, so a manual action and a scheduler tick can never act on the bot at the same time.
# Status is collected in a background runspace, so the window never freezes while the app is slow to answer.
#
# Documentation screenshots: -SnapshotPath out.png [-SnapshotScale 1.25] [-Fixture fixture.ps1] renders this exact
# window off-screen with data from a fixture (which replaces the bot-facing functions) and exits.
param([string]$SnapshotPath, [double]$SnapshotScale = 1.0, [string]$Fixture,
      [ValidateSet('Main', 'Settings', 'Activity', 'Details')][string]$SnapshotWindow = 'Main')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
. "$PSScriptRoot\ts-common.ps1"
$script:Snapshot = [bool]$SnapshotPath
if ($Fixture) { . $Fixture }

Add-Type @'
using System; using System.Runtime.InteropServices;
public static class TscWin {
  [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
}
'@

# ---------- single instance ----------
if (-not $Snapshot) {
  $script:UiLock = Enter-TsLock 'ui'
  if (-not $UiLock) {
    $h = [TscWin]::FindWindow($null, 'Trade Secrets Control')
    if ($h -ne [IntPtr]::Zero) { [void][TscWin]::ShowWindow($h, 9); [void][TscWin]::SetForegroundWindow($h) }
    exit 0
  }
}

# ---------- theme (shared look with RGB Lights: dark, quiet borders, blue/violet accent) ----------
$script:Theme = @{
  Bg = '#111318'; S1 = '#171A20'; Line = '#232731'; Subtle = '#1E222A'; SubtleHover = '#262B35'; SubtlePressed = '#2E3440'
  Text = '#ECEEF3'; Text2 = '#A6ADBB'; Text3 = '#868E9E'
  Accent = '#2F6FE4'; AccentHover = '#3D7BEF'; AccentPressed = '#2861CC'; Violet = '#8B6CF6'; Focus = '#8AB4FF'
  Ok = '#3FB950'; Warn = '#E3A93B'; Fail = '#F2675B'; Neutral = '#6E7685'
  OkBg = '#15231A'; WarnBg = '#272114'; FailBg = '#2A1918'; AccentBg = '#161F33'
  Icon = '#B8C6FF'; Tile = '#1C2233'
}
# Honour Windows' "Animation effects" setting (reduced motion).
$script:Dur = if ([Windows.SystemParameters]::ClientAreaAnimation) { '0:0:0.18' } else { '0:0:0' }
$script:Icons = @{
  trend    = 'M4,17 L9.5,11.5 L13,15 L20,8 M15,8 H20 V13'
  clock    = 'M3.5,12 a8.5,8.5 0 1 0 17,0 a8.5,8.5 0 1 0 -17,0 M12,7.5 V12 L15,14'
  calendar = 'M5,5.5 H19 A1.5,1.5 0 0 1 20.5,7 V19 A1.5,1.5 0 0 1 19,20.5 H5 A1.5,1.5 0 0 1 3.5,19 V7 A1.5,1.5 0 0 1 5,5.5 Z M3.5,10 H20.5 M8,3.5 V7 M16,3.5 V7'
  memory   = 'M2.5,7.5 H21.5 V15.5 H2.5 Z M5.5,10 H8 V13 H5.5 Z M10.75,10 H13.25 V13 H10.75 Z M16,10 H18.5 V13 H16 Z M5,15.5 V18 M9,15.5 V18 M15,15.5 V18 M19,15.5 V18'
  activity = 'M3,12.5 H7 L9.5,6 L14,19 L16.5,12.5 H21'
}
$styles = @"
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <FontFamily x:Key="UiFont">Segoe UI Variable Text, Segoe UI</FontFamily>
  <FontFamily x:Key="IconFont">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
  <Duration x:Key="Dur">$Dur</Duration>
  <SolidColorBrush x:Key="Bg" Color="$($Theme.Bg)"/>
  <SolidColorBrush x:Key="Line" Color="$($Theme.Line)"/>
  <SolidColorBrush x:Key="Text" Color="$($Theme.Text)"/>
  <SolidColorBrush x:Key="Text2" Color="$($Theme.Text2)"/>
  <SolidColorBrush x:Key="Text3" Color="$($Theme.Text3)"/>
  <SolidColorBrush x:Key="Subtle" Color="$($Theme.Subtle)"/>
  <LinearGradientBrush x:Key="AccentGrad" StartPoint="0,0" EndPoint="1,0"><GradientStop Color="$($Theme.Accent)" Offset="0"/><GradientStop Color="$($Theme.Violet)" Offset="1"/></LinearGradientBrush>
  <LinearGradientBrush x:Key="AccentGradHover" StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#3D7BEF" Offset="0"/><GradientStop Color="#977AF8" Offset="1"/></LinearGradientBrush>
  <Style x:Key="BaseButton" TargetType="Button">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="Foreground" Value="$($Theme.Text)"/>
    <Setter Property="Background" Value="$($Theme.Subtle)"/>
    <Setter Property="Height" Value="34"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="{TemplateBinding Background}" CornerRadius="8" BorderThickness="1.5" BorderBrush="Transparent" Padding="14,0">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="$($Theme.Focus)"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.42"/><Setter Property="Cursor" Value="Arrow"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource BaseButton}">
    <Setter Property="Background" Value="{StaticResource AccentGrad}"/>
    <Setter Property="Foreground" Value="#FFFFFF"/>
    <Setter Property="FontWeight" Value="SemiBold"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource AccentGradHover}"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="Secondary" TargetType="Button" BasedOn="{StaticResource BaseButton}">
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="$($Theme.SubtleHover)"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="$($Theme.SubtlePressed)"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="Quiet" TargetType="Button" BasedOn="{StaticResource BaseButton}">
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="Foreground" Value="$($Theme.Text2)"/>
    <Setter Property="Height" Value="32"/>
    <Setter Property="FontSize" Value="12.5"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="$($Theme.Subtle)"/><Setter Property="Foreground" Value="$($Theme.Text)"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="$($Theme.SubtleHover)"/></Trigger>
    </Style.Triggers>
  </Style>
  <Style x:Key="Ghost" TargetType="ButtonBase">
    <Setter Property="Foreground" Value="$($Theme.Text2)"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ButtonBase">
        <Border x:Name="B" Background="Transparent" CornerRadius="6" BorderThickness="1.5" BorderBrush="Transparent" Padding="{TemplateBinding Padding}">
          <ContentPresenter VerticalAlignment="Center" RecognizesAccessKey="True"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$($Theme.Subtle)"/><Setter Property="Foreground" Value="$($Theme.Text)"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="$($Theme.Focus)"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <Style x:Key="Link" TargetType="Button" BasedOn="{StaticResource Ghost}">
    <Setter Property="Foreground" Value="$($Theme.Focus)"/><Setter Property="FontSize" Value="12.5"/><Setter Property="Padding" Value="6,1"/>
  </Style>
  <Style x:Key="Master" TargetType="ToggleButton">
    <Setter Property="Width" Value="56"/><Setter Property="Height" Value="30"/><Setter Property="Cursor" Value="Hand"/>
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ToggleButton">
        <Grid>
          <Border x:Name="Ring" CornerRadius="17" Margin="-3" BorderThickness="2" BorderBrush="Transparent"/>
          <Border x:Name="Track" CornerRadius="15" Background="#262B35" BorderThickness="1" BorderBrush="#3A404C"/>
          <Border x:Name="Lit" CornerRadius="15" Opacity="0" Background="{StaticResource AccentGrad}"/>
          <Ellipse x:Name="Knob" Width="22" Height="22" HorizontalAlignment="Left" Margin="4,0,0,0" Fill="#8A92A3">
            <Ellipse.RenderTransform><TranslateTransform x:Name="KnobX" X="0"/></Ellipse.RenderTransform>
          </Ellipse>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Knob" Property="Fill" Value="#FFFFFF"/>
            <Setter TargetName="Track" Property="BorderBrush" Value="Transparent"/>
            <Trigger.EnterActions><BeginStoryboard><Storyboard>
              <DoubleAnimation Storyboard.TargetName="KnobX" Storyboard.TargetProperty="X" To="26" Duration="{StaticResource Dur}"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
              <DoubleAnimation Storyboard.TargetName="Lit" Storyboard.TargetProperty="Opacity" To="1" Duration="{StaticResource Dur}"/>
            </Storyboard></BeginStoryboard></Trigger.EnterActions>
            <Trigger.ExitActions><BeginStoryboard><Storyboard>
              <DoubleAnimation Storyboard.TargetName="KnobX" Storyboard.TargetProperty="X" To="0" Duration="{StaticResource Dur}"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
              <DoubleAnimation Storyboard.TargetName="Lit" Storyboard.TargetProperty="Opacity" To="0" Duration="{StaticResource Dur}"/>
            </Storyboard></BeginStoryboard></Trigger.ExitActions>
          </Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Track" Property="Background" Value="#303643"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="$($Theme.Focus)"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/><Setter Property="Cursor" Value="Arrow"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <Style x:Key="DarkMenu" TargetType="ContextMenu">
    <Setter Property="HasDropShadow" Value="False"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ContextMenu">
        <Border Background="#1F232B" BorderBrush="#323845" BorderThickness="1" CornerRadius="8" Padding="0,4" MinWidth="180">
          <StackPanel IsItemsHost="True"/>
        </Border>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <Style x:Key="DarkItem" TargetType="MenuItem">
    <Setter Property="Foreground" Value="$($Theme.Text)"/><Setter Property="FontSize" Value="12.5"/><Setter Property="FontFamily" Value="{StaticResource UiFont}"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Margin="4,0" Padding="10,7">
          <ContentPresenter ContentSource="Header" VerticalAlignment="Center" RecognizesAccessKey="True"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="#2A2F3A"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <Style x:Key="Tile" TargetType="Border">
    <Setter Property="CornerRadius" Value="8"/><Setter Property="Padding" Value="6"/><Setter Property="Background" Value="Transparent"/>
    <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="$($Theme.S1)"/></Trigger></Style.Triggers>
  </Style>
  <Style x:Key="IconBox" TargetType="Border">
    <Setter Property="Width" Value="36"/><Setter Property="Height" Value="36"/><Setter Property="CornerRadius" Value="8"/>
    <Setter Property="Background" Value="$($Theme.Tile)"/><Setter Property="VerticalAlignment" Value="Top"/>
  </Style>
  <Style x:Key="TileIcon" TargetType="Path">
    <Setter Property="Width" Value="20"/><Setter Property="Height" Value="20"/><Setter Property="Stretch" Value="Uniform"/>
    <Setter Property="Stroke" Value="$($Theme.Icon)"/><Setter Property="StrokeThickness" Value="1.5"/>
    <Setter Property="StrokeStartLineCap" Value="Round"/><Setter Property="StrokeEndLineCap" Value="Round"/><Setter Property="StrokeLineJoin" Value="Round"/>
  </Style>
  <Style x:Key="TileLabel" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="11.5"/><Setter Property="Foreground" Value="$($Theme.Text3)"/><Setter Property="TextWrapping" Value="Wrap"/>
  </Style>
  <Style x:Key="TileValue" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="13"/><Setter Property="Foreground" Value="$($Theme.Text)"/>
    <Setter Property="TextWrapping" Value="Wrap"/><Setter Property="TextTrimming" Value="CharacterEllipsis"/><Setter Property="MaxHeight" Value="54"/><Setter Property="Margin" Value="0,1,0,0"/>
  </Style>
  <Style x:Key="Label" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="12.5"/>
    <Setter Property="Foreground" Value="$($Theme.Text2)"/><Setter Property="VerticalAlignment" Value="Top"/><Setter Property="Margin" Value="0,9,12,0"/>
  </Style>
  <Style x:Key="SetLabel" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="13"/>
    <Setter Property="Foreground" Value="$($Theme.Text)"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="Margin" Value="0,10,12,0"/>
  </Style>
  <Style x:Key="SetHelp" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="12"/>
    <Setter Property="Foreground" Value="$($Theme.Text3)"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="Margin" Value="0,2,0,0"/>
  </Style>
  <Style x:Key="Value" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="13.5"/>
    <Setter Property="Foreground" Value="$($Theme.Text)"/><Setter Property="TextWrapping" Value="Wrap"/>
  </Style>
  <Style TargetType="TextBox">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="13"/>
    <Setter Property="Foreground" Value="$($Theme.Text)"/><Setter Property="Background" Value="$($Theme.Subtle)"/>
    <Setter Property="BorderBrush" Value="#2E3440"/><Setter Property="CaretBrush" Value="$($Theme.Text)"/>
    <Setter Property="Padding" Value="8,6"/><Setter Property="VerticalContentAlignment" Value="Center"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center" Focusable="False"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="$($Theme.Focus)"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <!-- Check boxes render as small switches (label left, switch right). -->
  <Style TargetType="CheckBox">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="13"/>
    <Setter Property="Foreground" Value="$($Theme.Text)"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="CheckBox">
        <Grid Background="Transparent">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <ContentPresenter VerticalAlignment="Center" Margin="0,0,16,0" RecognizesAccessKey="True" TextBlock.Foreground="{TemplateBinding Foreground}"/>
          <Grid Grid.Column="1" VerticalAlignment="Center">
            <Border x:Name="Ring" CornerRadius="12" Margin="-3" BorderThickness="2" BorderBrush="Transparent"/>
            <Border x:Name="Track" Width="40" Height="22" CornerRadius="11" Background="#262B35" BorderThickness="1" BorderBrush="#3A404C"/>
            <Ellipse x:Name="Knob" Width="14" Height="14" HorizontalAlignment="Left" Margin="4,0" Fill="#8A92A3"/>
          </Grid>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Track" Property="Background" Value="{StaticResource AccentGrad}"/><Setter TargetName="Track" Property="BorderBrush" Value="Transparent"/>
            <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/><Setter TargetName="Knob" Property="Fill" Value="#FFFFFF"/>
          </Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="$($Theme.Focus)"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
</ResourceDictionary>
"@
function New-TscWindow([string]$Xaml) {
  # Put the shared styles inside the window before parsing, so StaticResource lookups resolve.
  $i = $Xaml.IndexOf('>', $Xaml.IndexOf('<Window')) + 1
  $w = [Windows.Markup.XamlReader]::Parse($Xaml.Insert($i, "<Window.Resources>$styles</Window.Resources>"))
  $ico = Join-Path $PSScriptRoot 'app.ico'
  if (Test-Path $ico) { try { $w.Icon = [Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $ico)) } catch { } }
  $w.Add_SourceInitialized({ param($sender)
    try {   # dark title bar, rounded corners and a caption that matches the window (Windows 10 20H1+ / 11); ignored elsewhere
      $h = (New-Object Windows.Interop.WindowInteropHelper($sender)).Handle; $on = 1
      if ([TscWin]::DwmSetWindowAttribute($h, 20, [ref]$on, 4) -ne 0) { [void][TscWin]::DwmSetWindowAttribute($h, 19, [ref]$on, 4) }
      $corner = 2; [void][TscWin]::DwmSetWindowAttribute($h, 33, [ref]$corner, 4)
      $cap = 0x00181311; [void][TscWin]::DwmSetWindowAttribute($h, 35, [ref]$cap, 4)
      if ($sender.ResizeMode -eq 'CanMinimize') { $st = [TscWin]::GetWindowLong($h, -16); [void][TscWin]::SetWindowLong($h, -16, $st -band (-bnot 0x10000)) }   # no maximize button
    } catch { } })
  $w
}
function Get-ToneBrush([string]$tone) {
  $hex = switch ($tone) { 'ok' { $Theme.Ok } 'warn' { $Theme.Warn } 'fail' { $Theme.Fail } 'accent' { $Theme.Accent } default { $Theme.Neutral } }
  New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex))
}
function Get-Brush([string]$hex) { New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex)) }
function Get-Colour([string]$hex) { [Windows.Media.ColorConverter]::ConvertFromString($hex) }
$glyph = @{ ok = [string][char]0xE73E; warn = [string][char]0xE7BA; fail = [string][char]0xEA39; info = [string][char]0xE946; neutral = [string][char]0xE946; accent = [string][char]0xE946 }

# ---------- main window ----------
function New-InfoTile([string]$icon, [string]$label, [string]$valueName, [string]$subName, [string]$labelName) {
  $ln = if ($labelName) { " x:Name=`"$labelName`"" } else { '' }
  @"
      <Border Style="{StaticResource Tile}">
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border Style="{StaticResource IconBox}"><Path Style="{StaticResource TileIcon}" Data="$($Icons[$icon])"/></Border>
          <StackPanel Grid.Column="1" Margin="10,0,0,0" VerticalAlignment="Center">
            <TextBlock$ln Style="{StaticResource TileLabel}" Text="$label"/>
            <TextBlock x:Name="$valueName" Style="{StaticResource TileValue}"/>
            <TextBlock x:Name="$subName" Style="{StaticResource TileLabel}" Margin="0,1,0,0"/>
          </StackPanel>
        </Grid>
      </Border>
"@
}
$mainXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Trade Secrets Control" Width="384" SizeToContent="Height" ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen"
  Background="$($Theme.Bg)" Foreground="$($Theme.Text)" FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <StackPanel Margin="22,18,22,14">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <Grid Width="60" Height="60" VerticalAlignment="Top">
        <Ellipse x:Name="Halo" Margin="-8" Opacity="0">
          <Ellipse.Fill><RadialGradientBrush><GradientStop x:Name="HaloA" Color="#553FB950" Offset="0.45"/><GradientStop x:Name="HaloB" Color="#003FB950" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
        </Ellipse>
        <Ellipse Stroke="#2A2F3B" StrokeThickness="1" Fill="$($Theme.S1)"/>
        <Ellipse x:Name="Core" Margin="9">
          <Ellipse.Fill><RadialGradientBrush GradientOrigin="0.35,0.3"><GradientStop x:Name="CoreA" Color="#4A505E" Offset="0"/><GradientStop x:Name="CoreB" Color="#2A2F3A" Offset="0.6"/><GradientStop x:Name="CoreC" Color="#1A1D24" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
        </Ellipse>
        <Path x:Name="OrbIcon" Width="20" Height="20" Stretch="Uniform" Stroke="#FFFFFF" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Data="$($Icons.trend)"/>
      </Grid>
      <StackPanel Grid.Column="1" Margin="16,2,8,0" VerticalAlignment="Center">
        <TextBlock x:Name="StatusTitle" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="24" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="StatusSub" Margin="0,1,0,0" FontSize="12.5" Foreground="$($Theme.Text2)" TextWrapping="Wrap"/>
        <WrapPanel Margin="0,4,0,0">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Ellipse x:Name="SchedDot" Width="8" Height="8" Margin="0,1,7,0" VerticalAlignment="Center"/>
            <TextBlock x:Name="SchedValue" FontSize="12" Foreground="$($Theme.Text3)" VerticalAlignment="Center"/>
          </StackPanel>
          <Button x:Name="BtnPause" Style="{StaticResource Link}" Margin="4,0,0,0" VerticalAlignment="Center"/>
        </WrapPanel>
      </StackPanel>
      <ToggleButton x:Name="Master" Grid.Column="2" Style="{StaticResource Master}" VerticalAlignment="Top" Margin="0,15,0,0" AutomationProperties.Name="Bot"/>
    </Grid>

    <Border x:Name="Banner" Margin="0,14,0,0" CornerRadius="8" Padding="12,9" Visibility="Collapsed">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <TextBlock x:Name="BannerIcon" FontFamily="{StaticResource IconFont}" FontSize="14" Margin="0,1,9,0" VerticalAlignment="Top"/>
        <TextBlock x:Name="BannerText" Grid.Column="1" FontSize="12.5" Foreground="$($Theme.Text)" TextWrapping="Wrap"/>
      </Grid>
    </Border>

    <Border x:Name="MsgPanel" Margin="0,10,0,0" CornerRadius="8" Padding="12,9" Visibility="Collapsed">
      <StackPanel>
        <TextBlock x:Name="MsgText" FontSize="12.5" Foreground="$($Theme.Text)" TextWrapping="Wrap"/>
        <StackPanel x:Name="MsgButtons" Orientation="Horizontal" Margin="0,8,0,0" Visibility="Collapsed">
          <Button x:Name="MsgConfirm" Style="{StaticResource Secondary}" Height="30" Content="Stop a_nyway"/>
          <Button x:Name="MsgCancel" Style="{StaticResource Quiet}" Height="30" Margin="6,0,0,0" Content="_Cancel"/>
        </StackPanel>
      </StackPanel>
    </Border>

    <Grid Margin="2,16,0,4">
      <TextBlock Text="Today" FontSize="12.5" FontWeight="SemiBold" Foreground="$($Theme.Text2)" VerticalAlignment="Center"/>
      <Button x:Name="BtnMenu" Style="{StaticResource Ghost}" Padding="6,5" HorizontalAlignment="Right" Margin="0,0,-6,0" ToolTip="Settings and more" AutomationProperties.Name="Settings and more">
        <TextBlock FontFamily="{StaticResource IconFont}" FontSize="14" Text="&#xE713;"/>
        <Button.ContextMenu>
          <ContextMenu x:Name="Menu" Style="{StaticResource DarkMenu}">
            <MenuItem x:Name="BtnSettings" Header="S_ettings" Style="{StaticResource DarkItem}"/>
            <MenuItem x:Name="BtnActivity" Header="_Activity" Style="{StaticResource DarkItem}"/>
            <MenuItem x:Name="BtnDetails" Header="_Details" Style="{StaticResource DarkItem}"/>
          </ContextMenu>
        </Button.ContextMenu>
      </Button>
    </Grid>
    <UniformGrid Columns="2" Margin="-6,0,-6,0">
$(New-InfoTile 'clock' '' 'NextValue' 'NextCountdown' 'NextLabel')
$(New-InfoTile 'memory' 'Memory usage' 'MemoryValue' 'MemorySub')
    </UniformGrid>
    <StackPanel Margin="-6,0,-6,0">
$(New-InfoTile 'calendar' 'Market today' 'MarketValue' 'MarketSub')
$(New-InfoTile 'activity' 'Last activity' 'LastValue' 'LastWhen')
    </StackPanel>
  </StackPanel>
</Window>
"@
$script:W = New-TscWindow $mainXaml
$script:E = @{}
foreach ($n in 'Halo', 'HaloA', 'HaloB', 'Core', 'CoreA', 'CoreB', 'CoreC', 'OrbIcon', 'StatusTitle', 'StatusSub', 'Master', 'MemoryValue', 'MemorySub', 'Banner', 'BannerIcon', 'BannerText',
  'SchedDot', 'SchedValue', 'NextLabel', 'NextValue', 'NextCountdown', 'MarketValue', 'MarketSub', 'LastValue', 'LastWhen', 'MsgPanel', 'MsgText', 'MsgButtons',
  'MsgConfirm', 'MsgCancel', 'BtnPause', 'BtnMenu', 'Menu', 'BtnSettings', 'BtnActivity', 'BtnDetails') { $E[$n] = $W.FindName($n) }
[Windows.Automation.AutomationProperties]::SetName($E.StatusTitle, 'Bot status')
[Windows.Automation.AutomationProperties]::SetName($E.MemoryValue, 'Memory usage')
$E.MemoryValue.ToolTip = 'Private memory of the Trade Secrets page (its WebView2 renderer)'
try { [Windows.Automation.AutomationProperties]::SetLiveSetting($E.StatusTitle, 'Polite'); [Windows.Automation.AutomationProperties]::SetLiveSetting($E.MsgText, 'Polite') } catch { }

# Orb colours per status tone: highlight, body, rim, halo.
$script:OrbTones = @{
  ok      = @('#8BE7A8', '#2EA043', '#0E3B1C', '#553FB950')
  accent  = @('#7FA6FF', '#2F6FE4', '#0B1E57', '#552F6FE4')
  warn    = @('#F7CD7C', '#C98A1B', '#4A3209', '#40E3A93B')
  fail    = @('#FFA79E', '#D9483B', '#4A1512', '#40F2675B')
  neutral = @('#4A505E', '#2A2F3A', '#1A1D24', '#00000000')
}
function Set-Orb([string]$tone) {
  $c = $OrbTones[$tone]; if (-not $c) { $c = $OrbTones.neutral }
  $E.CoreA.Color = Get-Colour $c[0]; $E.CoreB.Color = Get-Colour $c[1]; $E.CoreC.Color = Get-Colour $c[2]
  $E.HaloA.Color = Get-Colour $c[3]; $hb = Get-Colour $c[3]; $hb.A = 0; $E.HaloB.Color = $hb
  $lit = $tone -ne 'neutral'
  $E.OrbIcon.Stroke = Get-Brush $(if ($lit) { '#FFFFFF' } else { '#8A92A3' })
  $E.Halo.Opacity = if ($lit) { 1 } else { 0 }
  if ($tone -eq 'accent' -and $Dur -ne '0:0:0') {   # gentle pulse while starting or stopping
    $pl = New-Object Windows.Media.Animation.DoubleAnimation 0.45, 1.0, ([Windows.Duration][TimeSpan]::FromSeconds(0.8)); $pl.AutoReverse = $true
    $pl.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever; $E.Core.BeginAnimation([Windows.UIElement]::OpacityProperty, $pl)
  } else { $E.Core.BeginAnimation([Windows.UIElement]::OpacityProperty, $null); $E.Core.Opacity = 1 }
}

$script:Data = $null; $script:NextAt = $null; $script:Op = $null; $script:ConfirmAt = $null; $script:Syncing = $false
function Show-Message([string]$text, [string]$tone = 'neutral', [switch]$Confirm) {
  if (-not $text) { $E.MsgPanel.Visibility = 'Collapsed'; return }
  $E.MsgText.Text = $text
  $E.MsgPanel.Background = Get-Brush $(switch ($tone) { 'ok' { $Theme.OkBg } 'warn' { $Theme.WarnBg } 'fail' { $Theme.FailBg } default { $Theme.AccentBg } })
  $E.MsgButtons.Visibility = if ($Confirm) { 'Visible' } else { 'Collapsed' }
  $E.MsgPanel.Visibility = 'Visible'
}
function Update-Countdown {
  if (-not $NextAt) { $E.NextCountdown.Visibility = 'Collapsed'; return }
  $d = $NextAt - (Get-TsNowET)
  $E.NextCountdown.Text = if ($d.TotalSeconds -le 0) { 'due now' } else { 'in ' + (Format-TsDuration $d) }
  $E.NextCountdown.Visibility = 'Visible'
}
function Set-Master([bool]$on, [bool]$enabled) {
  $script:Syncing = $true; $E.Master.IsChecked = $on; $script:Syncing = $false
  $E.Master.IsEnabled = $enabled
  $E.Master.ToolTip = if ($on) { 'Stop the bot once it isn''t processing an alert or trade, then close Trade Secrets. Automatic scheduling stays paused until the next trading day.' } else { 'Open Trade Secrets if needed and start the bot' }
}
function Update-View($data) {
  $script:Data = $data; $v = $data.View
  Set-Orb $v.StatusTone; $E.StatusTitle.Text = $v.StatusTitle
  $E.StatusSub.Text = $v.StatusSub; $E.StatusSub.Visibility = if ($v.StatusSub) { 'Visible' } else { 'Collapsed' }
  $E.MemoryValue.Text = $v.Memory; $E.MemoryValue.Foreground = if ($v.MemoryTone -eq 'warn') { Get-ToneBrush 'warn' } else { Get-Brush $Theme.Text }
  $E.MemorySub.Text = if ($v.MemoryTone -eq 'warn') { 'Above the restart limit' } else { '' }; $E.MemorySub.Visibility = if ($E.MemorySub.Text) { 'Visible' } else { 'Collapsed' }
  $E.SchedDot.Fill = Get-ToneBrush $v.SchedulingTone
  $E.SchedValue.Text = if ($v.Scheduling -eq 'Paused for today') { 'Paused for today' } else { 'Scheduling ' + "$($v.Scheduling)".ToLower() }
  $E.NextLabel.Text = $v.NextLabel; $E.NextValue.Text = $v.NextValue; $script:NextAt = $v.NextAtET; Update-Countdown
  $E.MarketValue.Text = $v.Market; $E.MarketSub.Visibility = 'Collapsed'
  $E.LastValue.Text = $v.Last; $E.LastValue.ToolTip = $v.Last
  $E.LastValue.Foreground = if ($v.LastTone -in 'warn', 'fail') { Get-ToneBrush $v.LastTone } else { Get-Brush $Theme.Text }
  $E.LastWhen.Text = $v.LastWhen; $E.LastWhen.Visibility = if ($v.LastWhen) { 'Visible' } else { 'Collapsed' }
  # The "paused for today" note only repeats the scheduling line under the title, so it isn't shown twice.
  if ($v.Banner -and -not ($v.Scheduling -eq 'Paused for today' -and $v.BannerTone -ne 'fail' -and $v.Banner -like 'Automation paused for today*')) {
    $E.Banner.Visibility = 'Visible'; $E.BannerText.Text = $v.Banner
    $E.BannerIcon.Text = $glyph[$v.BannerTone]; $E.BannerIcon.Foreground = Get-ToneBrush $v.BannerTone
    $E.Banner.Background = Get-Brush $(if ($v.BannerTone -eq 'fail') { $Theme.FailBg } else { $Theme.WarnBg })
  } else { $E.Banner.Visibility = 'Collapsed' }
  # Master switch = "the bot is running". On -> Stop, off -> Start; disabled while busy or when that action isn't possible.
  $idle = -not $Op
  $running = [bool]($data.Status -and $data.Status.Valid -and $data.Status.Started)
  if ($Op) { Set-Master ($Op.Action -eq 'Start') $false }
  else { Set-Master $running ($idle -and $(if ($running) { $v.CanStop } else { $v.CanStart })) }
  $E.BtnPause.Content = $(switch ($v.PauseText) { 'Turn on' { 'Turn _on' } 'Resume' { '_Resume' } default { '_Pause' } }); $E.BtnPause.IsEnabled = $v.CanPause
  $E.BtnPause.ToolTip = switch ($v.PauseText) { 'Pause' { 'Pause automatic scheduling for 24 hours' } 'Resume' { 'Resume automatic scheduling now. During trading hours the bot may be started again within 5 minutes.' } 'Turn on' { 'Turn on automatic scheduling' } default { $null } }
}

# ---------- background refresh ----------
$script:Bg = $null; $script:BgHandle = $null
function Start-Refresh([switch]$Fresh) {
  if ($Snapshot) { Update-View (Get-TsUiData -Fresh); return }
  if ($BgHandle -and -not $BgHandle.IsCompleted) { return }
  if (-not $Bg) {
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $script:Bg = [powershell]::Create(); $Bg.Runspace = $rs
    [void]$Bg.AddScript(". '$($PSScriptRoot -replace "'", "''")\ts-common.ps1'").Invoke(); $Bg.Commands.Clear()
  }
  $Bg.Commands.Clear(); [void]$Bg.AddCommand('Get-TsUiData'); if ($Fresh) { [void]$Bg.AddParameter('Fresh') }
  $script:BgHandle = $Bg.BeginInvoke()
}
function Receive-Refresh {
  if (-not $BgHandle -or -not $BgHandle.IsCompleted) { return }
  try { $r = $Bg.EndInvoke($BgHandle); if ($r.Count) { Update-View $r[0] } else { throw 'no data' } }
  catch {
    # Never keep showing an old (possibly healthy) state that can no longer be verified.
    Set-Orb 'warn'; $E.StatusTitle.Text = 'Status unavailable'
    $E.StatusSub.Text = "Couldn't refresh: $($_.Exception.Message)"; $E.StatusSub.Visibility = 'Visible'; $E.MemoryValue.Text = '—'
    $E.Master.IsEnabled = $false
  }
  $script:BgHandle = $null
}

# ---------- actions ----------
function Start-Operation([string]$Action) {
  $label = if ($Action -eq 'Start') { 'Starting the bot…' } elseif ($Action -eq 'StopForce') { 'Stopping the bot…' } else { 'Stopping the bot once it is idle…' }
  Show-Message $label 'accent'
  $args2 = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSScriptRoot\ts-scheduler.ps1`" -Action $Action"
  $out = Join-Path $TsRoot 'last-action.txt'; Remove-Item $out -ErrorAction SilentlyContinue
  $p = Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $args2 -WindowStyle Hidden -PassThru -RedirectStandardOutput $out
  $null = $p.Handle   # keep a handle open, otherwise ExitCode is empty once the process has exited
  $script:Op = @{ Process = $p; Action = $Action; Out = $out; At = Get-Date }
  Set-Master ($Action -eq 'Start') $false; Set-Orb 'accent'
  Start-Refresh -Fresh
}
function Receive-Operation {
  if (-not $Op -or -not $Op.Process.HasExited) { return }
  $code = $Op.Process.ExitCode; $action = $Op.Action; $out = $Op.Out; $script:Op = $null
  # Prefer the child's own message for failures, so an older Activity entry is never shown as this action's result.
  $reported = try { ((Get-Content -LiteralPath $out -ErrorAction Stop) -join ' ').Trim() } catch { '' }
  $s = try { Get-TsState -ReadOnly } catch { $null }
  $text = if ($code -eq 0 -and $s -and $s.last) { $s.last.text }
          elseif ($reported) { $reported.Substring(0, 1).ToUpper() + $reported.Substring(1) + $(if ($reported -notmatch '[.!]$') { '.' }) } else { '' }
  switch ($code) {
    0 { Show-Message $text 'ok' }
    2 {
      $st = if ($Data -and $Data.Status) { $Data.Status.Action } else { 'busy' }
      Show-Message "The bot is handling something right now ($st). Stopping it now could interrupt an alert or trade." 'warn' -Confirm
      $script:ConfirmAt = Get-Date
    }
    3 { Show-Message 'Another operation is in progress. Try again in a minute.' 'warn' }
    default { Show-Message $(if ($text) { $text } else { 'The operation failed. See Activity for details.' }) 'fail' }
  }
  Start-Refresh -Fresh
}
function Set-Config([scriptblock]$change, [string]$done) {
  try { [void](Update-TsConfig $change); Show-Message $done 'ok' } catch { Show-Message "Couldn't save: $($_.Exception.Message)" 'fail' }
  Start-Refresh -Fresh
}

# Checked/Unchecked (not Click) so mouse, keyboard and screen-reader toggles all act; ignored while the view syncs it.
$E.Master.Add_Checked({ if (-not $script:Syncing) { Start-Operation 'Start' } })
$E.Master.Add_Unchecked({ if (-not $script:Syncing) { Start-Operation 'Stop' } })
$E.BtnMenu.Add_Click({ $E.Menu.PlacementTarget = $E.BtnMenu; $E.Menu.Placement = 'Bottom'; $E.Menu.IsOpen = $true })
$E.MsgConfirm.Add_Click({
  # A confirmation older than 30 s is based on an old reading: check again instead of forcing.
  if ($script:ConfirmAt -and ((Get-Date) - $script:ConfirmAt).TotalSeconds -le 30) { Start-Operation 'StopForce' } else { Start-Operation 'Stop' }
  $script:ConfirmAt = $null })
$E.MsgCancel.Add_Click({ Show-Message $null })
$E.BtnPause.Add_Click({
  if (-not $Data) { return }
  switch ($Data.View.PauseText) {
    'Turn on' {
      # Sets itself up: if the scheduled task is missing (never installed, or removed), register it first.
      $ok = $true
      try { if (-not (Get-TsTaskInfo (Get-TsConfig)).Installed) { [void](& "$PSScriptRoot\install.ps1" -NoShortcut) } }
      catch { $ok = $false; Show-Message "Couldn't set up the scheduler: $($_.Exception.Message)" 'fail' }
      if ($ok) { Set-Config { param($c) $c.enabled = $true } 'Automatic scheduling is on.' }
    }
    'Resume' { Set-Config { param($c) $c.pausedUntil = $null; $c.overrideDate = $null } 'Automatic scheduling resumed.' }
    default { Set-Config { param($c) $c.pausedUntil = (Get-TsNowET).AddHours(24).ToString('s') } 'Automatic scheduling paused for 24 hours.' }
  }
})

# ---------- secondary windows ----------
function Show-Settings([switch]$NoDialog) {
  $c = try { Get-TsConfig } catch { ConvertTo-TsConfig $null }
  $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Settings - Trade Secrets Control" Width="456" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
  Background="$($Theme.Bg)" FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <StackPanel Margin="22,18,22,16">
    <TextBlock Text="Settings" FontSize="18" FontWeight="SemiBold" Foreground="$($Theme.Text)"/>
    <TextBlock Text="All times are US Eastern (ET). Market holidays and early closes are handled automatically." FontSize="12" Foreground="$($Theme.Text2)" TextWrapping="Wrap" Margin="0,4,0,12"/>
    <CheckBox x:Name="Enabled" Content="Automatic scheduling" Margin="0,0,0,8"/>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="88"/></Grid.ColumnDefinitions>
      <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
      <TextBlock Style="{StaticResource SetLabel}" Text="Automatic start time"/>
      <TextBox x:Name="Launch" Grid.Column="1" Margin="0,6,0,0" VerticalAlignment="Top" ToolTip="24-hour time, ET (for example 09:10)"/>
      <TextBlock Grid.Row="1" Style="{StaticResource SetLabel}" Text="Latest automatic start"/>
      <TextBox x:Name="LastLaunch" Grid.Row="1" Grid.Column="1" Margin="0,6,0,0" VerticalAlignment="Top" ToolTip="24-hour time, ET. No automatic starts or restarts after this."/>
      <StackPanel Grid.Row="2" Margin="0,0,12,0">
        <TextBlock Style="{StaticResource SetLabel}" Text="Shutdown delay after market close (minutes)"/>
        <TextBlock Style="{StaticResource SetHelp}" Text="The bot is shut down once it's idle, meaning it isn't processing an alert or trade. PC inactivity doesn't matter."/>
      </StackPanel>
      <TextBox x:Name="CloseAfter" Grid.Row="2" Grid.Column="1" Margin="0,6,0,0" VerticalAlignment="Top"/>
      <StackPanel Grid.Row="3" Margin="0,0,12,0">
        <TextBlock Style="{StaticResource SetLabel}" Text="Shutdown attempt cutoff"/>
        <TextBlock Style="{StaticResource SetHelp}" Text="If the bot is still busy at this time, leave it running and notify me."/>
      </StackPanel>
      <TextBox x:Name="GiveUp" Grid.Row="3" Grid.Column="1" Margin="0,6,0,0" VerticalAlignment="Top" ToolTip="24-hour time, ET (for example 19:00)"/>
    </Grid>
    <CheckBox x:Name="MemRestart" Margin="0,16,0,0" Content="Allow memory-triggered restarts during trading hours"/>
    <TextBlock Style="{StaticResource SetHelp}" Margin="24,2,0,0" Text="Off by default. The daily shutdown normally clears accumulated memory without interrupting trading. When on, the bot is only restarted while idle."/>
    <TextBlock x:Name="Error" FontSize="12.5" Foreground="$($Theme.Fail)" TextWrapping="Wrap" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
      <Button x:Name="Save" Style="{StaticResource Primary}" Width="96" Content="_Save" IsDefault="True"/>
      <Button x:Name="Cancel" Style="{StaticResource Secondary}" Width="96" Margin="8,0,0,0" Content="_Cancel" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
"@
  $sw = New-TscWindow $x; $f = @{}; foreach ($n in 'Enabled', 'Launch', 'LastLaunch', 'CloseAfter', 'GiveUp', 'MemRestart', 'Error', 'Save', 'Cancel') { $f[$n] = $sw.FindName($n) }
  $f.Enabled.IsChecked = [bool]$c.enabled; $f.Launch.Text = $c.launchAtET; $f.LastLaunch.Text = $c.lastLaunchAtET
  $f.CloseAfter.Text = "$($c.closeAfterMinutes)"; $f.GiveUp.Text = $c.closeGiveUpAtET; $f.MemRestart.IsChecked = [bool]$c.memoryRestartDuringSession
  [Windows.Automation.AutomationProperties]::SetName($f.Launch, 'Automatic start time, ET'); [Windows.Automation.AutomationProperties]::SetName($f.LastLaunch, 'Latest automatic start, ET')
  [Windows.Automation.AutomationProperties]::SetName($f.CloseAfter, 'Shutdown delay after market close, minutes'); [Windows.Automation.AutomationProperties]::SetName($f.GiveUp, 'Shutdown attempt cutoff, ET')
  $script:Sf = $f; $script:Sw = $sw
  $f.Save.Add_Click({
    $f = $script:Sf; $sw = $script:Sw
    $vals = @{ en = [bool]$f.Enabled.IsChecked; l = $f.Launch.Text.Trim(); ll = $f.LastLaunch.Text.Trim(); ca = $f.CloseAfter.Text.Trim(); g = $f.GiveUp.Text.Trim(); m = [bool]$f.MemRestart.IsChecked }
    try {
      [void](Update-TsConfig { param($cfg)
        $cfg.enabled = $vals.en; $cfg.launchAtET = $vals.l; $cfg.lastLaunchAtET = $vals.ll; $cfg.closeGiveUpAtET = $vals.g; $cfg.memoryRestartDuringSession = $vals.m
        $n = 0; if (-not [int]::TryParse($vals.ca, [ref]$n)) { throw 'Shutdown delay must be a whole number of minutes' }; $cfg.closeAfterMinutes = $n })
      $sw.DialogResult = $true
    } catch { $f.Error.Text = ($_.Exception.Message -replace '^invalid settings: ', ''); $f.Error.Visibility = 'Visible' }
  })
  if ($NoDialog) { return $sw }
  $sw.Owner = $W; if ($sw.ShowDialog()) { Show-Message 'Settings saved.' 'ok'; Start-Refresh -Fresh }
}
function Show-Activity([switch]$NoDialog) {
  $s = Get-TsState -ReadOnly; $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US')
  $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Activity - Trade Secrets Control" Width="460" Height="440" WindowStartupLocation="CenterOwner"
  Background="$($Theme.Bg)" FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <DockPanel Margin="22,18,22,16">
    <TextBlock DockPanel.Dock="Top" Text="Activity" FontSize="18" FontWeight="SemiBold" Foreground="$($Theme.Text)" Margin="0,0,0,10"/>
    <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
      <Button x:Name="Log" Style="{StaticResource Quiet}" Content="Open technical _log"/>
      <Button x:Name="Close" Style="{StaticResource Secondary}" Width="96" Margin="8,0,0,0" Content="_Close" IsCancel="True"/>
    </StackPanel>
    <ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="List"/></ScrollViewer>
  </DockPanel>
</Window>
"@
  $aw = New-TscWindow $x; $list = $aw.FindName('List')
  $items = @($s.history); if (-not $items) { $items = @([pscustomobject]@{ at = $null; outcome = 'info'; text = 'No activity yet' }) }
  foreach ($h in $items) {
    $g = New-Object Windows.Controls.Grid; $g.Margin = '0,0,0,10'
    foreach ($w0 in 'Auto', '*') { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $w0; $g.ColumnDefinitions.Add($cd) }
    $ic = New-Object Windows.Controls.TextBlock; $ic.FontFamily = 'Segoe Fluent Icons, Segoe MDL2 Assets'; $ic.FontSize = 12; $ic.Margin = '0,3,9,0'
    $tone = switch ($h.outcome) { 'ok' { 'ok' } 'warn' { 'warn' } 'fail' { 'fail' } default { 'neutral' } }
    $ic.Text = $glyph[$tone]; $ic.Foreground = Get-ToneBrush $tone
    $sp = New-Object Windows.Controls.StackPanel; [Windows.Controls.Grid]::SetColumn($sp, 1)
    $t1 = New-Object Windows.Controls.TextBlock; $t1.Text = $h.text; $t1.FontSize = 13; $t1.Foreground = Get-Brush $Theme.Text; $t1.TextWrapping = 'Wrap'
    $sp.Children.Add($t1) | Out-Null
    if ($h.at) { $t2 = New-Object Windows.Controls.TextBlock; $t2.Text = ([datetime]$h.at).ToString('ddd MMM d, h:mm tt', $ci) + ' ET'; $t2.FontSize = 12; $t2.Foreground = Get-Brush $Theme.Text2; $sp.Children.Add($t2) | Out-Null }
    $g.Children.Add($ic) | Out-Null; $g.Children.Add($sp) | Out-Null; $list.Children.Add($g) | Out-Null
  }
  $aw.FindName('Log').Add_Click({ $f = Get-TsLogFile; if (Test-Path $f) { Start-Process notepad.exe "`"$f`"" } })
  $script:Aw = $aw; $aw.FindName('Close').Add_Click({ $script:Aw.Close() })
  if ($NoDialog) { return $aw }
  $aw.Owner = $W; [void]$aw.ShowDialog()
}
function Get-DetailsText {
  $d = $Data; $c = $d.Config; $lines = New-Object Collections.Generic.List[string]
  $add = { param($k, $v) $lines.Add(('{0,-22} {1}' -f $k, $v)) }
  & $add 'Controller version' $TsVersion
  & $add 'Data folder' $TsRoot
  & $add 'Log file' (Get-TsLogFile)
  if ($d.ConfigError) { & $add 'Settings' "ERROR: $($d.ConfigError)" }
  if ($d.Task -and $d.Task.Installed) {
    & $add 'Scheduler task' "$($c.taskPath)$($c.taskName) - $($d.Task.State)"
    & $add 'Task trigger' $d.Task.Trigger
    & $add 'Task last run' ('{0}  (result 0x{1:X})' -f $d.Task.LastRun, $d.Task.LastResult)
    & $add 'Task next run' $d.Task.NextRun
  } else { & $add 'Scheduler task' 'not installed' }
  & $add 'Last scheduler result' $d.State.lastResult
  & $add 'Last scheduler run' "$($d.State.lastRun) ET"
  & $add 'Today' ("launches {0}/{1}, Start attempts {2}/{3}" -f $d.State.launches, $c.maxLaunchesPerDay, $d.State.startAttempts, $c.maxStartAttemptsPerDay)
  & $add 'Bot processes' $(if ($d.Processes) { ($d.Processes | ForEach-Object { "pid $($_.Id)$(if ($_.HasWindow) { ' (window)' })" }) -join ', ' } else { 'none' })
  & $add 'Controlled instance' $(if ($d.State.ownedPid) { "pid $($d.State.ownedPid)" } else { 'none' })
  if ($d.Status) { & $add 'Status endpoint' $(if ($d.Status.Valid) { "valid; started=$($d.Status.Started); action='$($d.Status.Action)'" } else { "not valid ($($d.Status.Reason))" }) }
  if ($d.Renderer) { & $add 'WebView2 renderer' ("pid {0}; private {1:N0} MB; working set {2:N0} MB; renderers {3}" -f $d.Renderer.Id, $d.Renderer.PrivateMB, $d.Renderer.WorkingSetMB, $d.Renderer.Count) }
  $lines -join "`r`n"
}
function Show-Details([switch]$NoDialog) {
  $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Details - Trade Secrets Control" Width="640" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
  Background="$($Theme.Bg)" FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <StackPanel Margin="22,18,22,16">
    <TextBlock Text="Details" FontSize="18" FontWeight="SemiBold" Foreground="$($Theme.Text)"/>
    <TextBlock Text="Unofficial add-on, not affiliated with the makers of Trade Secrets. Technical information for troubleshooting." TextWrapping="Wrap" FontSize="12" Foreground="$($Theme.Text2)" Margin="0,4,0,12"/>
    <TextBox x:Name="Info" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" FontSize="12" TextWrapping="Wrap" BorderThickness="0" Padding="10,8"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
      <Button x:Name="Copy" Style="{StaticResource Secondary}" Width="96" Content="Co_py"/>
      <Button x:Name="Close" Style="{StaticResource Secondary}" Width="96" Margin="8,0,0,0" Content="_Close" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
"@
  $dw = New-TscWindow $x; $info = $dw.FindName('Info'); $info.Text = Get-DetailsText
  [Windows.Automation.AutomationProperties]::SetName($info, 'Technical details')
  $script:Dw = $dw; $script:DInfo = $info
  $dw.FindName('Copy').Add_Click({ [Windows.Clipboard]::SetText($script:DInfo.Text) })
  $dw.FindName('Close').Add_Click({ $script:Dw.Close() })
  if ($NoDialog) { return $dw }
  $dw.Owner = $W; [void]$dw.ShowDialog()
}
$E.BtnSettings.Add_Click({ Show-Settings })
$E.BtnActivity.Add_Click({ Show-Activity })
$E.BtnDetails.Add_Click({ Show-Details })

# ---------- snapshot mode (documentation screenshots) ----------
function Save-Snapshot($win, [string]$path, [double]$scale) {
  $win.WindowStartupLocation = 'Manual'; $win.Left = -10000; $win.Top = -10000; $win.ShowInTaskbar = $false; $win.ShowActivated = $false
  $win.Show(); $win.UpdateLayout()
  $root = $win.Content; $m = $root.Margin
  $fw = $root.ActualWidth + $m.Left + $m.Right; $fh = $root.ActualHeight + $m.Top + $m.Bottom
  $wpx = [int][math]::Ceiling($fw * $scale); $hpx = [int][math]::Ceiling($fh * $scale)
  $dpi = 96.0 * $scale
  $bmp = [Windows.Media.Imaging.RenderTargetBitmap]::new($wpx, $hpx, $dpi, $dpi, [Windows.Media.PixelFormats]::Pbgra32)
  $dv = New-Object Windows.Media.DrawingVisual; $ctx = $dv.RenderOpen()
  $ctx.DrawRectangle((Get-Brush $Theme.Bg), $null, (New-Object Windows.Rect(0, 0, $fw, $fh)))
  $ctx.DrawRectangle((New-Object Windows.Media.VisualBrush($root)), $null, (New-Object Windows.Rect($m.Left, $m.Top, $root.ActualWidth, $root.ActualHeight))); $ctx.Close()
  $bmp.Render($dv)
  $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
  $fs = [IO.File]::Create($path); try { $enc.Save($fs) } finally { $fs.Dispose() }
  # Clipping check: any single-line text wider than the space it was given.
  $clipped = New-Object Collections.Generic.List[string]
  $walk = { param($el)
    if ($el -is [Windows.Controls.TextBlock] -and $el.IsVisible -and $el.TextWrapping -eq 'NoWrap' -and $el.Text) {
      $el.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
      $slot = [Windows.Controls.Primitives.LayoutInformation]::GetLayoutSlot($el).Width - $el.Margin.Left - $el.Margin.Right
      $avail = [Math]::Min($el.ActualWidth, $slot)
      if ($el.DesiredSize.Width - $el.Margin.Left - $el.Margin.Right -gt $avail + 0.5) { $clipped.Add("'$($el.Text)' needs $([int]$el.DesiredSize.Width) px, has $([int]$avail)") }
    }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($el); $i++) { & $walk ([Windows.Media.VisualTreeHelper]::GetChild($el, $i)) }
  }
  & $walk $win
  $win.Close()
  [pscustomobject]@{ Path = $path; Width = $wpx; Height = $hpx; Clipped = @($clipped) }
}
if ($Snapshot) {
  Update-View (Get-TsUiData -Fresh)
  $target = switch ($SnapshotWindow) { 'Settings' { Show-Settings -NoDialog } 'Activity' { Show-Activity -NoDialog } 'Details' { Show-Details -NoDialog } default { $W } }
  Save-Snapshot $target $SnapshotPath $SnapshotScale | ConvertTo-Json -Compress
  return
}

# ---------- run ----------
$fast = New-Object Windows.Threading.DispatcherTimer; $fast.Interval = [TimeSpan]::FromMilliseconds(250)
$fast.Add_Tick({ Receive-Refresh; Receive-Operation })
$slow = New-Object Windows.Threading.DispatcherTimer; $slow.Interval = [TimeSpan]::FromSeconds(5)
$slow.Add_Tick({ Start-Refresh })
$clock = New-Object Windows.Threading.DispatcherTimer; $clock.Interval = [TimeSpan]::FromSeconds(1)
$clock.Add_Tick({ Update-Countdown })
$W.Add_Loaded({ Start-Refresh -Fresh; $fast.Start(); $slow.Start(); $clock.Start(); $E.Master.Focus() | Out-Null })
$W.Add_Closed({ $fast.Stop(); $slow.Stop(); $clock.Stop(); if ($Bg) { $Bg.Dispose() }; Exit-TsLock $UiLock })
# initial placeholder so nothing flashes empty
$E.StatusTitle.Text = 'Checking…'; Set-Orb 'neutral'; $E.MemoryValue.Text = '—'; Set-Master $false $false
[void]$W.ShowDialog()
