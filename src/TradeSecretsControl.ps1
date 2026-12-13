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
# -Open Updates (used by the update notification) opens Settings at its Updates section, also in an already open window.
param([string]$SnapshotPath, [double]$SnapshotScale = 1.0, [string]$Fixture,
      [ValidateSet('Main', 'Settings', 'Activity', 'Details')][string]$SnapshotWindow = 'Main', [ValidateSet('', 'Updates')][string]$Open = '')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
. "$PSScriptRoot\ts-common.ps1"
. "$PSScriptRoot\app-id.ps1"; Set-AppId 'TradeSecretsController.Control'   # own taskbar button and icon (not PowerShell's)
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
    if ($Open) { try { [IO.File]::WriteAllText((Join-Path $TsRoot 'open-settings.txt'), $Open) } catch { } }   # the open window picks it up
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
    <Style x:Key="KbFocus"><Setter Property="Control.Template"><Setter.Value><ControlTemplate><Border Margin="-3" CornerRadius="9" BorderThickness="2" BorderBrush="$($Theme.Focus)" SnapsToDevicePixels="True"/></ControlTemplate></Setter.Value></Setter></Style>
  <!-- Thin dark scrollbar (instead of the white Windows one): no arrows, transparent track, a rounded thumb that
       brightens on hover. Hidden until the pointer is over the list or the keyboard is in it; the mouse wheel and keys
       scroll either way. Applies to every scrollable area, including dropdown lists. -->
  <Style x:Key="ScrollThumb" TargetType="Thumb">
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
      <Border x:Name="T" CornerRadius="3" Background="$($Theme.SubtlePressed)"/>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="$($Theme.Text3)"/></Trigger>
        <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="$($Theme.Text2)"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="ScrollBar">
    <Setter Property="Width" Value="6"/><Setter Property="MinWidth" Value="6"/><Setter Property="Background" Value="Transparent"/>
    <Setter Property="Opacity" Value="0"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
      <Track x:Name="PART_Track" IsDirectionReversed="True" Margin="0,2">
        <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}"/></Track.Thumb>
      </Track>
    </ControlTemplate></Setter.Value></Setter>
    <Style.Triggers>
      <DataTrigger Binding="{Binding IsMouseOver, RelativeSource={RelativeSource AncestorType=ScrollViewer}}" Value="True"><Setter Property="Opacity" Value="1"/></DataTrigger>
      <DataTrigger Binding="{Binding IsKeyboardFocusWithin, RelativeSource={RelativeSource AncestorType=ScrollViewer}}" Value="True"><Setter Property="Opacity" Value="1"/></DataTrigger>
    </Style.Triggers>
  </Style>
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
    <Setter Property="FocusVisualStyle" Value="{StaticResource KbFocus}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="{TemplateBinding Background}" CornerRadius="8" BorderThickness="1.5" BorderBrush="Transparent" Padding="14,0">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
          </Border>
          <ControlTemplate.Triggers>
            
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Background" Value="$($Theme.Subtle)"/><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter Property="Cursor" Value="Arrow"/></Trigger>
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
    <Setter Property="Foreground" Value="$($Theme.Text2)"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource KbFocus}"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ButtonBase">
        <Border x:Name="B" Background="Transparent" CornerRadius="6" BorderThickness="1.5" BorderBrush="Transparent" Padding="{TemplateBinding Padding}">
          <ContentPresenter VerticalAlignment="Center" RecognizesAccessKey="True"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$($Theme.Subtle)"/><Setter Property="Foreground" Value="$($Theme.Text)"/></Trigger>
          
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
    <Setter Property="FocusVisualStyle" Value="{StaticResource KbFocus}"/>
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
          
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <!-- Check boxes render as small switches (label left, switch right). -->
  <Style TargetType="CheckBox">
    <Setter Property="FontFamily" Value="{StaticResource UiFont}"/><Setter Property="FontSize" Value="13"/>
    <Setter Property="Foreground" Value="$($Theme.Text)"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource KbFocus}"/>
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
          
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
</ResourceDictionary>
"@
function Add-AppTitleBar($win, [string]$title, [string]$iconPath, [bool]$canMinimize, [string]$bg, [string]$fg) {
  # One title bar drawn by the app (WindowChrome): no separate Windows caption above it. Dragging, snapping,
  # Alt+F4 and Alt+Space keep working because Windows still treats the top 34 px as the caption.
  $ch = New-Object System.Windows.Shell.WindowChrome
  $ch.CaptionHeight = 34; $ch.ResizeBorderThickness = New-Object Windows.Thickness 0; $ch.GlassFrameThickness = New-Object Windows.Thickness 0
  $ch.UseAeroCaptionButtons = $false; $ch.CornerRadius = New-Object Windows.CornerRadius 0
  [System.Windows.Shell.WindowChrome]::SetWindowChrome($win, $ch)
  $min = if ($canMinimize) { 'Visible' } else { 'Collapsed' }
  $iconEl = if ($iconPath -and (Test-Path $iconPath)) { "<Image Source=`"$iconPath`" Width=`"16`" Height=`"16`" Margin=`"14,0,9,0`" VerticalAlignment=`"Center`"/>" } else { '<Border Width="14"/>' }
  $bar = [Windows.Markup.XamlReader]::Parse(@"
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  xmlns:shell="clr-namespace:System.Windows.Shell;assembly=PresentationFramework" Height="34" Background="$bg">
  <Grid.Resources>
    <Style x:Key="Cap" TargetType="Button">
      <Setter Property="Width" Value="44"/><Setter Property="Height" Value="34"/><Setter Property="Foreground" Value="$fg"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="shell:WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="Transparent"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#262B35"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="#2E3440"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
  </Grid.Resources>
  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
    $iconEl
    <TextBlock x:Name="CapTitle" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="12" Foreground="$fg" VerticalAlignment="Center"/>
  </StackPanel>
  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
    <Button x:Name="CapMin" Style="{StaticResource Cap}" Visibility="$min" ToolTip="Minimize" AutomationProperties.Name="Minimize">
      <TextBlock FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="10" Text="&#xE921;"/>
    </Button>
    <Button x:Name="CapClose" Style="{StaticResource Cap}" ToolTip="Close" AutomationProperties.Name="Close">
      <TextBlock FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="10" Text="&#xE8BB;"/>
    </Button>
  </StackPanel>
</Grid>
"@)
  $bar.FindName('CapTitle').Text = $title
  $close = $bar.FindName('CapClose'); $close.Tag = $win; $bar.FindName('CapMin').Tag = $win
  $close.Add_MouseEnter({ param($b) $b.Template.FindName('B', $b).Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString('#C42B1C')) })
  $close.Add_MouseLeave({ param($b) $b.Template.FindName('B', $b).Background = [Windows.Media.Brushes]::Transparent })
  $close.Add_Click({ param($b) $b.Tag.Close() })
  $bar.FindName('CapMin').Add_Click({ param($b) $b.Tag.WindowState = 'Minimized' })
  $content = $win.Content; $win.Content = $null
  $dock = New-Object Windows.Controls.DockPanel; $dock.LastChildFill = $true
  [Windows.Controls.DockPanel]::SetDock($bar, 'Top'); [void]$dock.Children.Add($bar); [void]$dock.Children.Add($content)
  $win.Content = $dock
}
function New-TscWindow([string]$Xaml) {
  # Put the shared styles inside the window before parsing, so StaticResource lookups resolve.
  $i = $Xaml.IndexOf('>', $Xaml.IndexOf('<Window')) + 1
  $w = [Windows.Markup.XamlReader]::Parse($Xaml.Insert($i, "<Window.Resources>$styles</Window.Resources>"))
  $ico = Join-Path $PSScriptRoot 'app.ico'
  if (Test-Path $ico) { try { $w.Icon = [Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $ico)) } catch { } }
  $w.Add_SourceInitialized({ param($win)
    try {   # dark title bar, rounded corners and a caption that matches the window (Windows 10 20H1+ / 11); ignored elsewhere
      $h = (New-Object Windows.Interop.WindowInteropHelper($win)).Handle; $on = 1
      if ([TscWin]::DwmSetWindowAttribute($h, 20, [ref]$on, 4) -ne 0) { [void][TscWin]::DwmSetWindowAttribute($h, 19, [ref]$on, 4) }
      $corner = 2; [void][TscWin]::DwmSetWindowAttribute($h, 33, [ref]$corner, 4)
      $cap = 0x00181311; [void][TscWin]::DwmSetWindowAttribute($h, 35, [ref]$cap, 4)
      if ($win.ResizeMode -eq 'CanMinimize') { $st = [TscWin]::GetWindowLong($h, -16); [void][TscWin]::SetWindowLong($h, -16, $st -band (-bnot 0x10000)) }   # no maximize button
    } catch { } })
  Add-AppTitleBar $w ($w.Title -replace ' - Trade Secrets Control$', '') $ico ($w.ResizeMode -ne 'NoResize') $Theme.Bg $Theme.Text2
  $w
}
function Get-ToneBrush([string]$tone) {
  $hex = switch ($tone) { 'ok' { $Theme.Ok } 'warn' { $Theme.Warn } 'fail' { $Theme.Fail } 'accent' { $Theme.Accent } default { $Theme.Neutral } }
  New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex))
}
function Get-Brush([string]$hex) { New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex)) }
function Get-Colour([string]$hex) { [Windows.Media.ColorConverter]::ConvertFromString($hex) }
$glyph = @{ ok = [string][char]0xE73E; warn = [string][char]0xE7BA; fail = [string][char]0xEA39; info = [string][char]0xE946; neutral = [string][char]0xE946; accent = [string][char]0xE946 }

# ---------- main window: session console ----------
# Two status cells (bot | scheduling), the next automatic action as a countdown, the market-day timeline headed by the
# market's status, two distinct controls (bot start/stop, scheduling pause/resume), then memory and last activity.
$script:StripStart = 4.0; $script:StripEnd = 20.0; $script:StripW = 340.0   # strip covers 4 AM - 8 PM ET
$mainXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Trade Secrets Control" Width="384" SizeToContent="Height" ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen"
  Background="$($Theme.Bg)" Foreground="$($Theme.Text)" FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <StackPanel Margin="22,14,22,12">
    <Border CornerRadius="10" BorderBrush="$($Theme.Line)" BorderThickness="1" Background="#15181E">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <StackPanel Margin="14,12,10,13">
          <TextBlock Text="BOT" FontSize="10.5" FontWeight="SemiBold" Foreground="$($Theme.Text3)"/>
          <StackPanel Orientation="Horizontal" Margin="0,3,0,0">
            <Ellipse x:Name="BotDot" Width="9" Height="9" Margin="0,2,8,0" VerticalAlignment="Center"/>
            <TextBlock x:Name="StatusTitle" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="16.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
          </StackPanel>
          <TextBlock x:Name="StatusSub" FontSize="12" Foreground="$($Theme.Text2)" Margin="0,3,0,0" TextWrapping="Wrap"/>
        </StackPanel>
        <Rectangle Grid.Column="1" Width="1" Fill="$($Theme.Line)"/>
        <StackPanel Grid.Column="2" Margin="14,12,10,13">
          <TextBlock Text="SCHEDULE" FontSize="10.5" FontWeight="SemiBold" Foreground="$($Theme.Text3)"/>
          <StackPanel Orientation="Horizontal" Margin="0,3,0,0">
            <Ellipse x:Name="SchedDot" Width="9" Height="9" Margin="0,2,8,0" VerticalAlignment="Center"/>
            <TextBlock x:Name="SchedValue" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="16.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
          </StackPanel>
          <TextBlock x:Name="SchedSub" FontSize="12" Foreground="$($Theme.Text2)" Margin="0,3,0,0" TextWrapping="Wrap"/>
        </StackPanel>
      </Grid>
    </Border>

    <Border x:Name="Banner" Margin="0,10,0,0" CornerRadius="8" Padding="12,9" Visibility="Collapsed">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <TextBlock x:Name="BannerIcon" FontFamily="{StaticResource IconFont}" FontSize="14" Margin="0,1,9,0" VerticalAlignment="Top"/>
        <TextBlock x:Name="BannerText" Grid.Column="1" FontSize="12.5" Foreground="$($Theme.Text)" TextWrapping="Wrap"/>
      </Grid>
    </Border>

    <TextBlock x:Name="NextLabel" Margin="1,18,0,0" FontSize="12" FontWeight="SemiBold" Foreground="$($Theme.Text2)"/>
    <Grid Margin="1,0,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <TextBlock x:Name="NextCountdown" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="30" FontWeight="SemiBold" Margin="0,0,10,0" VerticalAlignment="Bottom"
        Typography.NumeralAlignment="Tabular"/>
      <StackPanel x:Name="NextSide" Grid.Column="1" VerticalAlignment="Bottom" Margin="0,0,0,5">
        <TextBlock x:Name="NextValue" FontSize="13" FontWeight="SemiBold" HorizontalAlignment="Right" TextAlignment="Right" TextWrapping="Wrap"/>
        <TextBlock x:Name="NextSub" FontSize="12" Foreground="$($Theme.Text2)" HorizontalAlignment="Right" TextAlignment="Right" Margin="0,1,0,0"/>
      </StackPanel>
    </Grid>

    <Rectangle Height="1" Fill="$($Theme.Line)" Margin="0,14,0,12"/>
    <Grid x:Name="MarketRow" Margin="1,0,0,9">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Ellipse x:Name="MarketDot" Width="8" Height="8" Margin="0,1,7,0" VerticalAlignment="Center"/>
        <TextBlock x:Name="MarketValue" FontSize="13" FontWeight="SemiBold" VerticalAlignment="Center"/>
        <TextBlock x:Name="MarketNote" FontSize="12" Foreground="$($Theme.Text3)" Margin="6,0,0,0" VerticalAlignment="Center"/>
      </StackPanel>
      <TextBlock x:Name="MarketSub" Grid.Column="2" FontSize="12" Foreground="$($Theme.Text2)" Margin="10,0,0,0" VerticalAlignment="Center"/>
    </Grid>
    <Canvas x:Name="Strip" Height="26" Width="$StripW" HorizontalAlignment="Left" Background="Transparent">
      <Rectangle Canvas.Top="2" Width="$StripW" Height="6" RadiusX="3" RadiusY="3" Fill="$($Theme.SubtleHover)"/>
      <Rectangle x:Name="StripSession" Canvas.Top="2" Height="6" RadiusX="3" RadiusY="3" Fill="#6B7FA8"/>
      <Rectangle Canvas.Top="14" Width="$StripW" Height="6" RadiusX="3" RadiusY="3" Fill="$($Theme.SubtleHover)"/>
      <Rectangle x:Name="StripAuto" Canvas.Top="14" Height="6" RadiusX="3" RadiusY="3" Fill="{StaticResource AccentGrad}"/>
      <Rectangle x:Name="StripTail" Canvas.Top="14" Width="14" Height="6" RadiusX="3" RadiusY="3">
        <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#8B6CF6" Offset="0"/><GradientStop Color="#008B6CF6" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
      </Rectangle>
      <Rectangle x:Name="StripNow" Canvas.Top="0" Width="2" Height="22" RadiusX="1" RadiusY="1" Fill="#FFFFFF"/>
    </Canvas>
    <Grid Margin="0,7,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="92"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <Rectangle x:Name="LegMarketSw" Width="10" Height="5" RadiusX="2.5" RadiusY="2.5" Fill="#6B7FA8" Margin="1,0,8,0" VerticalAlignment="Center"/>
      <TextBlock x:Name="LegMarketName" Grid.Column="1" Text="Market hours" FontSize="12" Foreground="$($Theme.Text3)"/>
      <TextBlock x:Name="LegMarket" Grid.Column="2" FontSize="12" Foreground="$($Theme.Text2)"/>
      <Rectangle x:Name="LegBotSw" Grid.Row="1" Width="10" Height="5" RadiusX="2.5" RadiusY="2.5" Fill="{StaticResource AccentGrad}" Margin="1,4,8,0" VerticalAlignment="Center"/>
      <TextBlock x:Name="LegBotName" Grid.Row="1" Grid.Column="1" Text="Bot schedule" FontSize="12" Foreground="$($Theme.Text3)" Margin="0,4,0,0"/>
      <TextBlock x:Name="LegBot" Grid.Row="1" Grid.Column="2" FontSize="12" Foreground="$($Theme.Text2)" Margin="0,4,0,0"/>
    </Grid>
    <TextBlock x:Name="ClosedNote" Margin="2,6,0,0" FontSize="12" Foreground="$($Theme.Text2)" Visibility="Collapsed"/>

    <Grid Margin="0,14,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="8"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Button x:Name="BtnBot" Style="{StaticResource Secondary}" Height="34">
        <StackPanel Orientation="Horizontal"><TextBlock x:Name="BtnBotIcon" FontFamily="{StaticResource IconFont}" FontSize="12" Margin="0,1,8,0" VerticalAlignment="Center"/><TextBlock x:Name="BtnBotText" VerticalAlignment="Center"/></StackPanel>
      </Button>
      <Button x:Name="BtnPause" Grid.Column="2" Style="{StaticResource Secondary}" Height="34">
        <StackPanel Orientation="Horizontal"><TextBlock x:Name="BtnPauseIcon" FontFamily="{StaticResource IconFont}" FontSize="12" Margin="0,1,8,0" VerticalAlignment="Center"/><TextBlock x:Name="BtnPauseText" VerticalAlignment="Center"/></StackPanel>
      </Button>
    </Grid>

    <Border x:Name="MsgPanel" Margin="0,10,0,0" CornerRadius="8" Padding="12,9" Visibility="Collapsed">
      <StackPanel>
        <TextBlock x:Name="MsgText" FontSize="12.5" Foreground="$($Theme.Text)" TextWrapping="Wrap"/>
        <StackPanel x:Name="MsgButtons" Orientation="Horizontal" Margin="0,8,0,0" Visibility="Collapsed">
          <Button x:Name="MsgConfirm" Style="{StaticResource Secondary}" Height="30" Content="Stop a_nyway"/>
          <Button x:Name="MsgCancel" Style="{StaticResource Quiet}" Height="30" Margin="6,0,0,0" Content="_Cancel"/>
        </StackPanel>
      </StackPanel>
    </Border>

    <Rectangle Height="1" Fill="$($Theme.Line)" Margin="0,14,0,10"/>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="86"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <TextBlock x:Name="MemLabel" Text="Memory usage" FontSize="12" Foreground="$($Theme.Text3)" VerticalAlignment="Center"/>
      <Grid x:Name="MemoryTrack" Grid.Row="1" Grid.ColumnSpan="3" VerticalAlignment="Center" Margin="0,8,0,3" Height="4">
        <Grid.ColumnDefinitions><ColumnDefinition x:Name="MemFill" Width="0*"/><ColumnDefinition x:Name="MemRest" Width="1*"/></Grid.ColumnDefinitions>
        <Rectangle Grid.ColumnSpan="2" RadiusX="2" RadiusY="2" Fill="$($Theme.SubtleHover)"/>
        <Rectangle x:Name="MemoryBar" RadiusX="2" RadiusY="2" Fill="$($Theme.Ok)"/>
        <Grid Grid.ColumnSpan="2"><Grid.ColumnDefinitions><ColumnDefinition Width="4*"/><ColumnDefinition Width="1*"/></Grid.ColumnDefinitions>
          <Rectangle Width="1.5" Height="10" Margin="0,-3" HorizontalAlignment="Right" Fill="$($Theme.Text3)"/></Grid>
        <Grid Grid.ColumnSpan="2"><Grid.ColumnDefinitions><ColumnDefinition Width="3*"/><ColumnDefinition Width="2*"/></Grid.ColumnDefinitions>
          <Rectangle Width="1" Height="8" Margin="0,-2" HorizontalAlignment="Right" Fill="$($Theme.Text3)" Opacity="0.55"/></Grid>
      </Grid>
      <TextBlock x:Name="MemoryOff" Grid.Column="1" Grid.ColumnSpan="2" HorizontalAlignment="Right" FontSize="13" Foreground="$($Theme.Text2)" Text="Not running" Visibility="Collapsed"/>
      <TextBlock x:Name="MemoryValue" Grid.Column="1" Grid.ColumnSpan="2" HorizontalAlignment="Right" TextAlignment="Right" FontSize="13" FontWeight="SemiBold" Foreground="$($Theme.Text)" VerticalAlignment="Center" Margin="8,0,0,0"/>
      <TextBlock Grid.Row="2" Text="Last activity" FontSize="12" Foreground="$($Theme.Text3)" VerticalAlignment="Center" Margin="0,9,0,0"/>
      <Button x:Name="BtnLast" Grid.Row="2" Grid.Column="1" Grid.ColumnSpan="2" Style="{StaticResource Ghost}" Padding="6,3" Margin="-6,6,-6,0" HorizontalContentAlignment="Stretch"
        AutomationProperties.Name="Last activity, open Activity for details">
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <TextBlock x:Name="LastValue" FontSize="13" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
          <TextBlock x:Name="LastWhen" Grid.Column="1" FontSize="12" Foreground="$($Theme.Text2)" Margin="8,0,0,0" VerticalAlignment="Center"/>
          <TextBlock Grid.Column="2" FontFamily="{StaticResource IconFont}" FontSize="10" Text="&#xE76C;" Foreground="$($Theme.Text3)" Margin="6,1,0,0" VerticalAlignment="Center"/>
        </Grid>
      </Button>
    </Grid>

    <Rectangle Height="1" Fill="$($Theme.Line)" Margin="0,12,0,6"/>
    <Grid Margin="-14,0,-14,0">
      <StackPanel Orientation="Horizontal">
        <Button x:Name="BtnActivity" Style="{StaticResource Quiet}" AutomationProperties.Name="Activity">
          <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource IconFont}" FontSize="13" Text="&#xE81C;" Margin="0,1,7,0" VerticalAlignment="Center"/><AccessText Text="_Activity" VerticalAlignment="Center"/></StackPanel>
        </Button>
      </StackPanel>
      <Button x:Name="BtnSettings" Style="{StaticResource Quiet}" HorizontalAlignment="Right" AutomationProperties.Name="Settings">
        <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource IconFont}" FontSize="13" Text="&#xE713;" Margin="0,1,7,0" VerticalAlignment="Center"/><AccessText Text="S_ettings" VerticalAlignment="Center"/>
          <Ellipse x:Name="UpdateDot" Width="7" Height="7" Fill="$($Theme.Focus)" Margin="7,1,0,0" VerticalAlignment="Center" Visibility="Collapsed"/></StackPanel>
      </Button>
    </Grid>
  </StackPanel>
</Window>
"@
$script:W = New-TscWindow $mainXaml
$script:E = @{}
foreach ($n in 'BotDot', 'StatusTitle', 'StatusSub', 'SchedDot', 'SchedValue', 'SchedSub', 'Banner', 'BannerIcon', 'BannerText', 'NextLabel', 'NextCountdown', 'NextValue', 'NextSub', 'NextSide',
  'Strip', 'StripSession', 'StripAuto', 'StripTail', 'StripNow', 'MemLabel', 'LegMarketSw', 'LegMarketName', 'LegMarket', 'LegBotSw', 'LegBotName', 'LegBot', 'ClosedNote', 'BtnLast', 'BtnBot', 'BtnBotIcon', 'BtnBotText', 'BtnPause', 'BtnPauseIcon', 'BtnPauseText',
  'MsgPanel', 'MsgText', 'MsgButtons', 'MsgConfirm', 'MsgCancel', 'MarketValue', 'MarketSub', 'MarketDot', 'MarketNote', 'MarketRow', 'MemoryBar', 'MemoryValue', 'MemoryTrack', 'MemFill', 'MemRest', 'MemoryOff', 'LastValue', 'LastWhen',
  'BtnActivity', 'BtnSettings', 'UpdateDot') { $E[$n] = $W.FindName($n) }
[Windows.Automation.AutomationProperties]::SetName($E.StatusTitle, 'Bot status')
[Windows.Automation.AutomationProperties]::SetName($E.SchedValue, 'Scheduling')
[Windows.Automation.AutomationProperties]::SetName($E.NextCountdown, 'Time until the next automatic action')
try { [Windows.Automation.AutomationProperties]::SetLiveSetting($E.StatusTitle, 'Polite'); [Windows.Automation.AutomationProperties]::SetLiveSetting($E.MsgText, 'Polite') } catch { }
# One tooltip for the whole "Memory usage" row (label, bar, value), wrapped and shown long enough to read.
foreach ($m in $E.MemLabel, $E.MemoryTrack, $E.MemoryValue, $E.MemoryOff) { $m.ToolTip = New-Object Windows.Controls.ToolTip -Property @{ Content = $null }; [Windows.Controls.ToolTipService]::SetShowDuration($m, 30000) }
function Set-MemoryTip([string]$text) {
  foreach ($m in $E.MemLabel, $E.MemoryTrack, $E.MemoryValue, $E.MemoryOff) {
    $t = New-Object Windows.Controls.TextBlock; $t.Text = $text; $t.TextWrapping = 'Wrap'; $t.MaxWidth = 320; $m.ToolTip.Content = $t
    [Windows.Automation.AutomationProperties]::SetHelpText($m, $text)
  }
}

$script:Data = $null; $script:NextAt = $null; $script:Op = $null; $script:ConfirmAt = $null
$script:BotAction = $null; $script:PauseAction = $null
$ci0 = [Globalization.CultureInfo]::GetCultureInfo('en-US')
function Format-Short([datetime]$t) { $t.ToString('h:mm', $ci0) }
function Show-Message {
  # -Confirm shows the in-window Confirm button for a forced stop; it is not PowerShell's ShouldProcess prompt.
  [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSupportsShouldProcess', '', Justification = 'UI switch, not ShouldProcess')]
  param([string]$text, [string]$tone = 'neutral', [switch]$Confirm)
  if (-not $text) { $E.MsgPanel.Visibility = 'Collapsed'; return }
  $E.MsgText.Text = $text
  $E.MsgPanel.Background = Get-Brush $(switch ($tone) { 'ok' { $Theme.OkBg } 'warn' { $Theme.WarnBg } 'fail' { $Theme.FailBg } default { $Theme.AccentBg } })
  $E.MsgButtons.Visibility = if ($Confirm) { 'Visible' } else { 'Collapsed' }
  $E.MsgPanel.Visibility = 'Visible'
}
function Update-Countdown {
  $now = Get-TsNowET
  if ($NextAt) {
    $d = $NextAt - $now
    $E.NextCountdown.Text = if ($d.TotalSeconds -le 0) { 'Due now' } elseif ($d.TotalMinutes -lt 1) { '< 1m' } elseif ($d.TotalHours -lt 1) { '{0}m' -f [math]::Ceiling($d.TotalMinutes) } elseif ($d.TotalHours -lt 24) { '{0}h {1:00}m' -f [math]::Floor($d.TotalHours), $d.Minutes } else { '{0}d {1}h' -f [math]::Floor($d.TotalDays), $d.Hours }
  }
  if ($E.Strip.Visibility -eq 'Visible') { Set-StripX $E.StripNow $now 1 }
}
function Get-StripX([datetime]$t) {
  $h = ($t - $t.Date).TotalHours; [math]::Max(0.0, [math]::Min(1.0, ($h - $StripStart) / ($StripEnd - $StripStart))) * $StripW
}
function Set-StripX($el, [datetime]$t, [double]$offset) { [Windows.Controls.Canvas]::SetLeft($el, (Get-StripX $t) - $offset) }
function Format-Range([datetime]$a, [datetime]$b) { '{0} – {1}' -f $a.ToString('h:mm tt', $ci0), $b.ToString('h:mm tt', $ci0) }
function Set-Strip($v) {
  # Two lanes: market hours (top) and the bot's scheduled window (bottom), with a legend that names both.
  $E.Strip.Visibility = 'Visible'; $E.ClosedNote.Visibility = 'Collapsed'
  Set-StripX $E.StripNow $v.NowET 1; $E.StripNow.ToolTip = 'Now ' + $v.NowET.ToString('h:mm tt', $ci0) + ' ET'
  if (-not $v.SessionOpen) {
    $E.Strip.Visibility = 'Collapsed'
    $E.LegMarket.Text = 'Closed today'
    $E.LegBot.Text = 'Nothing scheduled today'; $E.LegBotSw.Opacity = 0.35; return
  }
  $E.StripSession.Visibility = 'Visible'
  $o = Get-StripX $v.SessionOpen; $c = Get-StripX $v.SessionClose
  [Windows.Controls.Canvas]::SetLeft($E.StripSession, $o); $E.StripSession.Width = [math]::Max(2, $c - $o)
  $E.LegMarket.Text = (Format-Range $v.SessionOpen $v.SessionClose) + ' ET'
  $active = $v.Scheduling -eq 'On' -and -not $script:SchedStale
  if ($v.AutoStartAt) {
    $a = Get-StripX $v.AutoStartAt; $b = Get-StripX $v.AutoStopAt
    $E.StripAuto.Visibility = 'Visible'; [Windows.Controls.Canvas]::SetLeft($E.StripAuto, $a); $E.StripAuto.Width = [math]::Max(2, $b - $a - 6)
    $E.StripTail.Visibility = 'Visible'; [Windows.Controls.Canvas]::SetLeft($E.StripTail, $b - 8)   # fading end: the stop is an attempt, not a cut-off
  } else { $E.StripAuto.Visibility = 'Collapsed'; $E.StripTail.Visibility = 'Collapsed' }
  $E.StripAuto.Opacity = if ($active) { 1.0 } else { 0.3 }; $E.StripTail.Opacity = $E.StripAuto.Opacity; $E.LegBotSw.Opacity = $E.StripAuto.Opacity
  $E.LegBot.Text = if (-not $v.AutoStartAt) { 'Nothing scheduled today' }
    elseif ($v.Scheduling -eq 'Off') { 'Off · manual start and stop' }
    elseif ($v.Scheduling -like 'Paused*') { 'Paused today' }
    else { (Format-Range $v.AutoStartAt $v.AutoStopAt) + ' ET' }
}
function Update-View($data) {
  $script:Data = $data; $v = $data.View
  $up = $data.Update.Available
  # Update available: a dot beside Settings (gone once that version or a newer one is installed).
  $E.UpdateDot.Visibility = if ($up) { 'Visible' } else { 'Collapsed' }
  $E.BtnSettings.ToolTip = if ($up) { "Update available: version $($up.version) (you have $TsVersion)" } else { $null }
  [Windows.Automation.AutomationProperties]::SetName($E.BtnSettings, $(if ($up) { "Settings, update available: version $($up.version)" } else { 'Settings' }))
  # Bot cell
  $E.BotDot.Fill = Get-ToneBrush $v.StatusTone; $E.StatusTitle.Text = if ($v.StatusTitle -eq 'Status unavailable') { 'Not responding' } else { $v.StatusTitle }
  $E.StatusSub.Text = if ($v.StatusTitle -eq 'Status unavailable') { 'Open, but not answering' } else { $v.StatusSub }; $E.StatusSub.Visibility = if ($v.StatusSub) { 'Visible' } else { 'Collapsed' }
  # Scheduling cell: the one place a pause is shown (no duplicate banner).
  $E.SchedDot.Fill = Get-ToneBrush $v.SchedulingTone
  $c = $data.Config
  switch ($v.Scheduling) {
    'On' { $E.SchedValue.Text = 'On'; $E.SchedSub.Text = 'Trading days, automatic' }
    'Off' { $E.SchedValue.Text = 'Off'; $E.SchedSub.Text = 'Manual start and stop' }
    'Paused' { $E.SchedValue.Text = 'Paused'; $E.SchedSub.Text = $(if ($c.pausedUntil) { 'Until ' + ([datetime]$c.pausedUntil).ToString('ddd h:mm tt', $ci0) } else { 'Temporarily' }) }
    'Paused for today' { $E.SchedValue.Text = 'Paused today'; $E.SchedSub.Text = 'Resumes next trading day' }
    default { $E.SchedValue.Text = "$($v.Scheduling)"; $E.SchedSub.Text = 'Settings need attention' }
  }
  $stale = $v.Banner -like "*hasn't run*" -or $v.Banner -like '*disabled in Task Scheduler*' -or $v.Banner -like "*isn't installed*"; $script:SchedStale = $stale
  if ($stale -and $v.Scheduling -eq 'On') {
    $E.SchedDot.Fill = Get-ToneBrush 'warn'; $E.SchedValue.Text = 'Not checking'
    $E.SchedSub.Text = if ($data.State -and $data.State.lastRun) { 'Last check ' + ([datetime]$data.State.lastRun).ToString('h:mm tt', $ci0) } else { 'Scheduler not set up' }
  }
  # Next automatic action: the countdown on the left, its time (bold) and qualifier on the right; without a countdown the
  # text takes the whole row.
  $setNext = { param([string]$main, [string]$sub, [bool]$wide)
    $al = if ($wide) { 'Left' } else { 'Right' }
    [Windows.Controls.Grid]::SetColumn($E.NextSide, $(if ($wide) { 0 } else { 1 })); [Windows.Controls.Grid]::SetColumnSpan($E.NextSide, $(if ($wide) { 2 } else { 1 }))
    $E.NextSide.HorizontalAlignment = $al; $E.NextSide.Margin = if ($wide) { '0,2,0,0' } else { '0,0,0,5' }
    foreach ($t in $E.NextValue, $E.NextSub) { $t.HorizontalAlignment = $al; $t.TextAlignment = $al }
    $E.NextValue.FontWeight = if ($wide) { 'Normal' } else { 'SemiBold' }; $E.NextValue.Foreground = Get-Brush $(if ($wide) { $Theme.Text2 } else { $Theme.Text })
    $E.NextValue.Text = $main; $E.NextSub.Text = $sub; $E.NextSub.Visibility = if ($sub) { 'Visible' } else { 'Collapsed' }
  }
  $script:NextAt = $v.NextAtET
  if ($v.StatusTone -eq 'accent' -or $Op) {
    $script:NextAt = $null; $E.NextLabel.Text = 'In progress'; $E.NextCountdown.Visibility = 'Collapsed'
    & $setNext $(if ("$($v.StatusTitle)$($Op.Action)" -match 'Start') { 'Opening Trade Secrets and starting the bot' } else { 'Stops as soon as no alert or trade is running' }) '' $true
  } elseif ($v.NextAtET) {
    $doubt = $stale -or $v.StatusTone -in 'warn', 'fail'   # can't promise the shutdown happens on time
    $E.NextLabel.Text = if ($v.Scheduling -like 'Paused*') { 'Schedule resumes' } elseif ($v.NextKind -eq 'stop') { 'Scheduled shutdown' } elseif ($v.NextKind -eq 'start') { 'Scheduled start' } else { $v.NextLabel }
    # "Mon 9:10 AM ET (8:10 AM local)": the ET time is the headline; the local time joins the qualifier underneath.
    $nv = [regex]::Match("$($v.NextValue)", '^(.*?)(?: \((.+)\))?$')
    $qual = if ($stale) { 'Scheduler not checking' } elseif ($v.NextKind -eq 'stop' -and $doubt) { 'Only if idle' } elseif ($v.NextKind -eq 'stop') { 'When idle' } else { '' }
    & $setNext $nv.Groups[1].Value ((@($qual, $nv.Groups[2].Value) | Where-Object { $_ }) -join ' · ') $false
    $E.NextCountdown.Foreground = Get-Brush $(if ($doubt) { $Theme.Text2 } else { $Theme.Text })
    $giveUp = if ($v.GiveUpAt) { $v.GiveUpAt.ToString('h:mm tt', $ci0) + ' ET' } else { 'the shutdown deadline' }
    $tip = if ($v.NextKind -eq 'stop') { "A planned attempt, not a guarantee: the bot is stopped only when it isn't handling an alert or trade. If it's still busy, the controller keeps trying until $giveUp (the shutdown deadline in Settings), then leaves it running and notifies you." } else { $null }
    $E.NextCountdown.ToolTip = $tip; $E.NextSide.ToolTip = $tip
    $E.NextCountdown.Visibility = 'Visible'
  } else {
    $E.NextLabel.Text = 'Next automatic action'; $E.NextCountdown.Visibility = 'Collapsed'
    & $setNext $(if ($v.Scheduling -eq 'Off') { 'None. Scheduling is off.' } else { "$($v.NextValue)" }) '' $true
  }
  Set-Strip $v; Update-Countdown
  # Market, memory, last
  $ms = $v.MarketStatus
  $E.MarketValue.Text = $(if ($ms.State -eq 'Unknown') { 'Market' } else { "Market $($ms.State.ToLower())" }); $E.MarketDot.Fill = Get-ToneBrush $ms.Tone
  $E.MarketValue.Foreground = if ($ms.Open) { Get-ToneBrush 'ok' } else { Get-Brush $Theme.Text }
  $E.MarketNote.Text = $(if ($ms.Note) { "· $($ms.Note)" } else { '' }); $E.MarketSub.Text = $ms.Detail
  [Windows.Automation.AutomationProperties]::SetName($E.MarketRow, ("Market {0}{1}. {2}" -f $ms.State.ToLower(), $(if ($ms.Note) { ", $($ms.Note)" }), $ms.Detail))
  $E.MemoryValue.Text = $v.Memory
  $lim = [math]::Max(1, [double]$v.MemoryLimitMB); $scale = $lim * 1.25
  if ($v.MemoryMB) {
    $E.MemoryTrack.Visibility = 'Visible'; $E.MemoryOff.Visibility = 'Collapsed'
    $fr = [math]::Max(0.015, [math]::Min(1.0, $v.MemoryMB / $scale))
    $E.MemFill.Width = New-Object Windows.GridLength($fr, 'Star'); $E.MemRest.Width = New-Object Windows.GridLength((1 - $fr + 0.0001), 'Star')
  } else { $E.MemoryTrack.Visibility = 'Collapsed'; $E.MemoryOff.Visibility = 'Visible'; $E.MemoryValue.Text = '' }
  # Bands: normal below 75 % of the restart limit, high up to the limit, over the limit above it.
  $hi = [int]($lim * 0.75)
  $band = if (-not $v.MemoryMB) { 'off' } elseif ($v.MemoryMB -gt $lim) { 'over' } elseif ($v.MemoryMB -ge $hi) { 'high' } else { 'normal' }
  $E.MemoryBar.Fill = Get-ToneBrush $(switch ($band) { 'over' { 'fail' } 'high' { 'warn' } default { 'ok' } })
  $E.MemoryValue.Foreground = Get-Brush $(switch ($band) { 'over' { $Theme.Fail } 'high' { $Theme.Warn } default { $Theme.Text } })
  if ($band -eq 'high') { $E.MemoryValue.Text = "$($v.Memory) · high" } elseif ($band -eq 'over') { $E.MemoryValue.Text = "$($v.Memory) · over" }
  Set-MemoryTip (Get-TsMemoryTip -LimitMB ([int]$lim) -HighMB $hi -RestartOn ([bool]($c -and $c.memoryRestartDuringSession)))
  # The row is narrow: show the event ("Bot stopped"); the reason after the dash is in the tooltip and in Activity.
  $first = (("$($v.Last)" -split '(?<=[.!?:])\s+', 2)[0] -split ' — ', 2)[0]; $E.LastValue.Text = $first -replace '[.:]$', ''; $E.BtnLast.ToolTip = "$($v.Last)`nClick for the full activity history."
  $E.LastValue.Foreground = if ($v.LastTone -in 'warn', 'fail') { Get-ToneBrush $v.LastTone } else { Get-Brush $Theme.Text }
  $E.LastWhen.Text = ("$($v.LastWhen)" -replace ' ET$', '')
  # Banner: only real problems (a pause is already shown in the Scheduling cell).
  $isPauseNote = $v.Banner -like 'Automation paused*'
  if ($v.Banner -and -not $isPauseNote) {
    $E.Banner.Visibility = 'Visible'; $E.BannerText.Text = $v.Banner
    $E.BannerIcon.Text = $glyph[$v.BannerTone]; $E.BannerIcon.Foreground = Get-ToneBrush $v.BannerTone
    $E.Banner.Background = Get-Brush $(if ($v.BannerTone -eq 'fail') { $Theme.FailBg } else { $Theme.WarnBg })
  } else { $E.Banner.Visibility = 'Collapsed' }
  # Bot control: Start when it isn't running/started, Stop when it is.
  $running = [bool]($data.Status -and $data.Status.Valid -and $data.Status.Started)
  if ($Op -or $v.StatusTone -eq 'accent') {
    $opAct = if ($Op) { $Op.Action } elseif ($v.StatusTitle -like 'Start*' -or $v.StatusTitle -like 'Restart*') { 'Start' } else { 'Stop' }
    $script:BotAction = $null; $E.BtnBot.IsEnabled = $true; $E.BtnBot.IsHitTestVisible = $false; $E.BtnBot.Focusable = $false; $E.BtnBot.Style = $W.FindResource('Secondary')
    $E.BtnBotIcon.Text = [string][char]0xE895; $E.BtnBotText.Text = $(if ($opAct -eq 'Start') { 'Starting…' } else { 'Stopping…' })
  } elseif ($running -or ($v.CanStop -and -not $v.CanStart)) {
    $script:BotAction = 'Stop'; $E.BtnBot.IsHitTestVisible = $true; $E.BtnBot.Focusable = $true; $E.BtnBot.IsEnabled = [bool]$v.CanStop; $E.BtnBot.Style = $W.FindResource('Secondary')
    $E.BtnBotIcon.Text = [string][char]0xE71A; $E.BtnBotText.Text = 'Stop bot'
    $E.BtnBot.ToolTip = 'Stop the bot once it isn''t handling an alert or trade, then close Trade Secrets. Automation then stays paused for the rest of today; Start bot resumes it.'
  } else {
    $script:BotAction = 'Start'; $E.BtnBot.IsHitTestVisible = $true; $E.BtnBot.Focusable = $true; $E.BtnBot.IsEnabled = [bool]$v.CanStart; $inSession = $v.SessionOpen -and $v.NowET -ge $v.SessionOpen -and $v.NowET -lt $v.SessionClose
    $E.BtnBot.Style = $W.FindResource($(if ($v.CanStart -and $inSession) { 'Primary' } else { 'Secondary' }))
    $E.BtnBotIcon.Text = [string][char]0xE768; $E.BtnBotText.Text = 'Start bot'
    $E.BtnBot.ToolTip = if ($v.CanStart -and $v.Scheduling -eq 'Paused for today') { 'Open Trade Secrets if needed, start the bot and resume automation for today' } elseif ($v.CanStart) { 'Open Trade Secrets if needed and start the bot' } else { "Can't start right now: $($v.StatusSub)" }
    [Windows.Controls.ToolTipService]::SetShowOnDisabled($E.BtnBot, $true)
  }
  # Scheduling control
  $script:PauseAction = $v.PauseText; $E.BtnPause.IsEnabled = [bool]$v.CanPause
  switch ($v.PauseText) {
    'Turn on' { $E.BtnPauseIcon.Text = [string][char]0xE823; $E.BtnPauseText.Text = 'Turn on schedule'; $E.BtnPause.ToolTip = 'Start and stop the bot automatically on trading days' }
    'Resume' { $E.BtnPauseIcon.Text = [string][char]0xE768; $E.BtnPauseText.Text = 'Resume schedule'; $E.BtnPause.ToolTip = 'Resume automatic scheduling now. During trading hours the bot may be started again within 5 minutes.' }
    default { $E.BtnPauseIcon.Text = [string][char]0xE769; $E.BtnPauseText.Text = 'Pause schedule'; $E.BtnPause.ToolTip = 'Pause automatic scheduling for 24 hours. The bot keeps its current state.' }
  }
  [Windows.Automation.AutomationProperties]::SetName($E.BtnBot, $E.BtnBotText.Text); [Windows.Automation.AutomationProperties]::SetName($E.BtnPause, $E.BtnPauseText.Text)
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
    $E.BotDot.Fill = Get-ToneBrush 'warn'; $E.StatusTitle.Text = 'Status unavailable'
    $E.StatusSub.Text = "Couldn't refresh: $($_.Exception.Message)"; $E.StatusSub.Visibility = 'Visible'; $E.MemoryValue.Text = '—'
    $E.BtnBot.IsEnabled = $false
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
  $E.BtnBot.IsEnabled = $false; $E.BtnBotIcon.Text = [string][char]0xE895; $E.BtnBotText.Text = $(if ($Action -eq 'Start') { 'Starting…' } else { 'Stopping…' })
  $E.BotDot.Fill = Get-ToneBrush 'accent'
  Start-Refresh -Fresh
}
function Receive-Operation {
  if (-not $Op -or -not $Op.Process.HasExited) { return }
  $code = $Op.Process.ExitCode; $out = $Op.Out; $script:Op = $null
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

$E.BtnBot.Add_Click({ if ($script:BotAction) { Start-Operation $script:BotAction } })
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
$script:ComboStyle = @"
  <Style TargetType="ComboBox">
    <Setter Property="Foreground" Value="$($Theme.Text)"/><Setter Property="FontSize" Value="13"/><Setter Property="Height" Value="32"/>
    <Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource KbFocus}"/>
    <Setter Property="ScrollViewer.VerticalScrollBarVisibility" Value="Auto"/><Setter Property="MaxDropDownHeight" Value="240"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton x:Name="Tg" Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
            <ToggleButton.Template><ControlTemplate TargetType="ToggleButton">
              <Border x:Name="B" Background="$($Theme.Subtle)" BorderBrush="#2E3440" BorderThickness="1" CornerRadius="6">
                <TextBlock Text="&#xE70D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="10" Foreground="$($Theme.Text2)" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
              </Border>
              <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$($Theme.SubtleHover)"/></Trigger></ControlTemplate.Triggers>
            </ControlTemplate></ToggleButton.Template>
          </ToggleButton>
          <Border x:Name="Ring" CornerRadius="6" BorderThickness="1.5" BorderBrush="Transparent" IsHitTestVisible="False"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" IsHitTestVisible="False" VerticalAlignment="Center" Margin="10,0,28,0" TextBlock.Foreground="$($Theme.Text)"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="None">
            <Border Background="#1F232B" BorderBrush="#323845" BorderThickness="1" CornerRadius="6" Margin="0,2,0,0" Padding="2"
              MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="{TemplateBinding MaxDropDownHeight}">
              <ScrollViewer><StackPanel IsItemsHost="True"/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
        <ControlTemplate.Triggers><Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="$($Theme.Focus)"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <Style TargetType="ComboBoxItem">
    <Setter Property="Foreground" Value="$($Theme.Text)"/><Setter Property="FontSize" Value="13"/>
    <Setter Property="Template"><Setter.Value>
      <ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="9,5"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="#2A2F3A"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="#243150"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value></Setter>
  </Style>
  <Style x:Key="Section" TargetType="TextBlock">
    <Setter Property="FontSize" Value="11.5"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="#9FB4FF"/><Setter Property="Margin" Value="0,22,0,2"/>
  </Style>
"@
$script:styles = $styles.Replace('</ResourceDictionary>', $ComboStyle + '</ResourceDictionary>')
function New-TimeItems([string]$from, [string]$to, [string]$current) {
  # 5-minute steps, shown as 12-hour times; the stored value stays 'HH:mm'. A non-grid current value is kept.
  $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US'); $list = New-Object Collections.Generic.List[object]
  $t = [datetime]::Today.Add([timespan]::Parse($from)); $end = [datetime]::Today.Add([timespan]::Parse($to))
  $vals = New-Object Collections.Generic.List[string]
  while ($t -le $end) { $vals.Add($t.ToString('HH:mm')); $t = $t.AddMinutes(5) }
  if ($current -and -not $vals.Contains($current)) { $vals.Add($current); $vals.Sort() }
  foreach ($v in $vals) { $it = New-Object Windows.Controls.ComboBoxItem; $it.Content = ([datetime]::Today.Add([timespan]::Parse($v))).ToString('h:mm tt', $ci); $it.Tag = $v; $list.Add($it) }
  $list
}
function Set-ComboItems($cb, $items, [string]$current) { foreach ($i in $items) { [void]$cb.Items.Add($i); if ("$($i.Tag)" -eq $current) { $cb.SelectedItem = $i } } }
function Get-LocalHint([string]$hhmm) {
  try { $et = (Get-TsNowET).Date.Add([timespan]::Parse($hhmm)); $l = ConvertTo-TsLocal $et
    if ($l -ne $et) { return $l.ToString('h:mm tt', [Globalization.CultureInfo]::GetCultureInfo('en-US')) + ' your time' } } catch { }
  ''
}
function Show-Settings([switch]$NoDialog, [switch]$Updates) {
  $c = try { Get-TsConfig } catch { ConvertTo-TsConfig $null }
  # One row: label (secondary information in its tooltip and help text) on the left, the control on the right.
  $row = { param($name, $label, $tip, $control)
@"
    <Grid Margin="0,10,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="124"/></Grid.ColumnDefinitions>
      <StackPanel Margin="0,0,14,0" VerticalAlignment="Center" Background="Transparent" ToolTip="$tip">
        <TextBlock Text="$label" FontSize="13" Foreground="$($Theme.Text)"/>
        <TextBlock x:Name="${name}Help" FontSize="11.5" Foreground="$($Theme.Text3)" TextWrapping="Wrap" Margin="0,2,0,0" Visibility="Collapsed"/>
      </StackPanel>
      $control
    </Grid>
"@ }
  $divider = "<Rectangle Height=`"1`" Fill=`"$($Theme.Line)`" Margin=`"0,16,0,0`"/>"
  $tipLast = 'No automatic starts or restarts after this time.'
  $tipDelay = 'How long after the market closes the bot is shut down. It stops only when no alert or trade is running.'
  $tipDeadline = 'If the bot is still busy at this time, it keeps running and you get a notification. It is never forced to stop. On early-close days the deadline moves earlier by the same amount.'
  $tipUpd = 'Checks GitHub for a newer version once a day and lets you know. Nothing is downloaded or installed unless you click Download.'
  $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Settings - Trade Secrets Control" Width="440" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
  Background="$($Theme.Bg)" FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <StackPanel Margin="22,16,22,16">
    <TextBlock Text="All times are Eastern (ET)." FontSize="12" Foreground="$($Theme.Text2)" Background="Transparent"
      ToolTip="Market holidays and early closes are handled automatically."/>

    <TextBlock Style="{StaticResource Section}" Text="Automatic scheduling" Margin="0,16,0,0"/>
    <CheckBox x:Name="Enabled" Margin="0,8,0,0" AutomationProperties.Name="Start and stop automatically" AutomationProperties.HelpText="On trading days only">
      <StackPanel><TextBlock Text="Start and stop automatically" FontSize="13"/><TextBlock Text="Trading days only" FontSize="11.5" Foreground="$($Theme.Text3)" Margin="0,2,0,0"/></StackPanel>
    </CheckBox>
$(& $row 'Launch' 'Start time' 'When the bot is started on trading days.' '<ComboBox x:Name="Launch" Grid.Column="1" AutomationProperties.Name="Start time, ET"/>')
$(& $row 'LastLaunch' 'Latest start time' $tipLast "<ComboBox x:Name=`"LastLaunch`" Grid.Column=`"1`" AutomationProperties.Name=`"Latest start time, ET`" AutomationProperties.HelpText=`"$tipLast`" ToolTip=`"$tipLast`"/>")
    $divider

    <TextBlock Style="{StaticResource Section}" Text="Shutdown" Margin="0,16,0,0"/>
$(& $row 'CloseAfter' 'Shutdown delay' $tipDelay "<ComboBox x:Name=`"CloseAfter`" Grid.Column=`"1`" AutomationProperties.Name=`"Shutdown delay after the close`" AutomationProperties.HelpText=`"$tipDelay`" ToolTip=`"$tipDelay`"/>")
$(& $row 'GiveUp' 'Shutdown deadline' $tipDeadline "<ComboBox x:Name=`"GiveUp`" Grid.Column=`"1`" AutomationProperties.Name=`"Shutdown deadline, ET`" AutomationProperties.HelpText=`"$tipDeadline`" ToolTip=`"$tipDeadline`"/>")
    <TextBlock Text="The bot only shuts down when idle. If it's still busy at the deadline, it keeps running and you're notified." FontSize="11.5"
      Foreground="$($Theme.Text3)" TextWrapping="Wrap" Margin="0,10,0,0"/>
    $divider

    <TextBlock Style="{StaticResource Section}" Text="Memory" Margin="0,16,0,0"/>
    <CheckBox x:Name="MemRestart" Margin="0,8,0,0" AutomationProperties.Name="Automatic memory restart">
      <StackPanel Background="Transparent"><TextBlock Text="Automatic memory restart" FontSize="13"/>
        <TextBlock x:Name="MemHelp" FontSize="11.5" Foreground="$($Theme.Text3)" Margin="0,2,0,0"/></StackPanel>
    </CheckBox>
    $divider

    <TextBlock x:Name="UpdSection" Style="{StaticResource Section}" Text="Updates" Margin="0,16,0,0"/>
    <CheckBox x:Name="UpdNotify" Margin="0,8,0,0" AutomationProperties.Name="Update notifications" AutomationProperties.HelpText="$tipUpd" ToolTip="$tipUpd">
      <TextBlock Text="Update notifications" FontSize="13"/>
    </CheckBox>
    <Border Margin="0,10,0,0" Padding="14,10,12,10" CornerRadius="8" Background="$($Theme.S1)" BorderBrush="$($Theme.Line)" BorderThickness="1">
      <StackPanel>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <StackPanel VerticalAlignment="Center" Margin="0,0,12,0">
            <TextBlock x:Name="UpdInstalled" FontSize="11.5" Foreground="$($Theme.Text3)"/>
            <TextBlock x:Name="UpdTitle" FontSize="13" Margin="0,2,0,0" TextWrapping="Wrap" Background="Transparent"/>
          </StackPanel>
          <Button x:Name="UpdAction" Grid.Column="1" Style="{StaticResource Secondary}" MinWidth="110" Height="32" VerticalAlignment="Center"><AccessText x:Name="UpdActionText"/></Button>
        </Grid>
        <Grid x:Name="UpdProgressRow" Margin="0,10,0,2" Visibility="Collapsed">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <Grid Height="4" VerticalAlignment="Center">
            <Grid.ColumnDefinitions><ColumnDefinition x:Name="UpdFill" Width="0*"/><ColumnDefinition x:Name="UpdRest" Width="1*"/></Grid.ColumnDefinitions>
            <Rectangle Grid.ColumnSpan="2" RadiusX="2" RadiusY="2" Fill="$($Theme.SubtleHover)"/>
            <Rectangle RadiusX="2" RadiusY="2" Fill="$($Theme.Accent)"/>
          </Grid>
          <TextBlock x:Name="UpdPercent" Grid.Column="1" FontSize="11.5" Foreground="$($Theme.Text2)" Margin="10,0,0,0" MinWidth="34" TextAlignment="Right"/>
        </Grid>
        <TextBlock x:Name="UpdSub" FontSize="11.5" Foreground="$($Theme.Text3)" TextWrapping="Wrap" Margin="0,8,0,0" Visibility="Collapsed"/>
        <TextBlock x:Name="UpdSteps" FontSize="11.5" Foreground="$($Theme.Text2)" TextWrapping="Wrap" Margin="0,8,0,0" Visibility="Collapsed"/>
      </StackPanel>
    </Border>
    <Grid Margin="-15.5,4,-15.5,0">
      <Button x:Name="UpdCheck" Style="{StaticResource Quiet}" Height="28" FontSize="11.5" HorizontalAlignment="Left" AutomationProperties.Name="Check for updates"
        ToolTip="Ask GitHub now whether a newer version is available">
        <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource IconFont}" FontSize="11.5" Text="&#xE72C;" Margin="0,1,6,0" VerticalAlignment="Center"/><AccessText x:Name="UpdCheckText" Text="Check for _updates" VerticalAlignment="Center"/></StackPanel>
      </Button>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="UpdRepo" Style="{StaticResource Quiet}" Height="28" FontSize="11.5" AutomationProperties.Name="Open the GitHub page"
          ToolTip="The project's page on GitHub: source code, documentation and security information">
          <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource IconFont}" FontSize="11.5" Text="&#xE8A7;" Margin="0,1,6,0" VerticalAlignment="Center"/><TextBlock Text="GitHub" VerticalAlignment="Center"/></StackPanel>
        </Button>
        <Button x:Name="UpdNotes" Style="{StaticResource Quiet}" Height="28" FontSize="11.5" Margin="-14,0,0,0" AutomationProperties.Name="Open the latest release"
          ToolTip="Release notes, downloads and SHA-256 checksums, to check or download it yourself">
          <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource IconFont}" FontSize="11.5" Text="&#xE8EC;" Margin="0,1,6,0" VerticalAlignment="Center"/><TextBlock Text="Latest release" VerticalAlignment="Center"/></StackPanel>
        </Button>
      </StackPanel>
    </Grid>
    $divider

    <TextBlock x:Name="Error" FontSize="12.5" Foreground="$($Theme.Fail)" TextWrapping="Wrap" Margin="0,12,0,0" Visibility="Collapsed"/>
    <Grid Margin="0,14,0,0">
      <Button x:Name="Details" Style="{StaticResource Quiet}" Height="28" Margin="-15.5,0,0,0" HorizontalAlignment="Left" VerticalAlignment="Center" FontSize="11.5"
        AutomationProperties.Name="Technical details" ToolTip="Version $([Security.SecurityElement]::Escape($TsVersion)), file locations and other information for troubleshooting">
        <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource IconFont}" FontSize="11.5" Text="&#xE946;" Margin="0,1,6,0" VerticalAlignment="Center"/><AccessText Text="_Technical details" VerticalAlignment="Center"/></StackPanel>
      </Button>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="Cancel" Style="{StaticResource Secondary}" Width="92" Content="_Cancel" IsCancel="True"/>
        <Button x:Name="Save" Style="{StaticResource Primary}" Width="92" Margin="8,0,0,0" Content="_Save" IsDefault="True"/>
      </StackPanel>
    </Grid>
  </StackPanel>
</Window>
"@
  $sw = New-TscWindow $x; $f = @{}
  foreach ($n in 'Enabled', 'Launch', 'LaunchHelp', 'LastLaunch', 'CloseAfter', 'GiveUp', 'MemRestart', 'MemHelp', 'Error', 'Save', 'Cancel', 'Details',
    'UpdSection', 'UpdNotify', 'UpdInstalled', 'UpdTitle', 'UpdSub', 'UpdAction', 'UpdActionText', 'UpdProgressRow', 'UpdFill', 'UpdRest', 'UpdPercent', 'UpdSteps', 'UpdRepo', 'UpdNotes', 'UpdCheck', 'UpdCheckText') { $f[$n] = $sw.FindName($n) }
  $f.Details.Add_Click({ Show-Details -Owner $script:Sw })
  $f.Enabled.IsChecked = [bool]$c.enabled; $f.MemRestart.IsChecked = [bool]$c.memoryRestartDuringSession; $f.UpdNotify.IsChecked = [bool]$c.updateNotifications
  Set-ComboItems $f.Launch (New-TimeItems '04:00' '16:00' $c.launchAtET) $c.launchAtET
  Set-ComboItems $f.LastLaunch (New-TimeItems '04:00' '16:00' $c.lastLaunchAtET) $c.lastLaunchAtET
  Set-ComboItems $f.GiveUp (New-TimeItems '16:00' '23:55' $c.closeGiveUpAtET) $c.closeGiveUpAtET
  $mins = [Collections.Generic.List[int]]@(0, 5, 10, 15, 20, 30, 45, 60); if (-not $mins.Contains([int]$c.closeAfterMinutes)) { $mins.Add([int]$c.closeAfterMinutes); $mins.Sort() }
  $mi = foreach ($m in $mins) { $it = New-Object Windows.Controls.ComboBoxItem; $it.Content = $(if ($m -eq 0) { 'Right away' } else { "$m minutes" }); $it.Tag = "$m"; $it }
  Set-ComboItems $f.CloseAfter $mi "$($c.closeAfterMinutes)"
  $gb = [int]$c.memoryRestartLimitMB / 1000.0
  $f.MemHelp.Text = 'Above {0} GB, when idle' -f $gb.ToString('0.#', [Globalization.CultureInfo]::GetCultureInfo('en-US'))
  $memTip = "Restarts the bot during market hours if its memory use goes above {0:N0} MB, and only while it isn't handling an alert or trade. Off by default: the daily shutdown already clears memory." -f [int]$c.memoryRestartLimitMB
  $f.MemRestart.ToolTip = $memTip; [Windows.Automation.AutomationProperties]::SetHelpText($f.MemRestart, $memTip)
  $script:Sf = $f; $script:Sw = $sw
  Initialize-UpdateSection $f $sw $Updates
  $hint = { $h = Get-LocalHint "$($script:Sf.Launch.SelectedItem.Tag)"; $script:Sf.LaunchHelp.Text = $h; $script:Sf.LaunchHelp.Visibility = $(if ($h) { 'Visible' } else { 'Collapsed' }) }
  & $hint; $f.Launch.Add_SelectionChanged($hint)
  $f.Save.Add_Click({
    $f = $script:Sf; $sw = $script:Sw
    $vals = @{ u = [bool]$f.UpdNotify.IsChecked; en = [bool]$f.Enabled.IsChecked; l = "$($f.Launch.SelectedItem.Tag)"; ll = "$($f.LastLaunch.SelectedItem.Tag)"; ca = "$($f.CloseAfter.SelectedItem.Tag)"; g = "$($f.GiveUp.SelectedItem.Tag)"; m = [bool]$f.MemRestart.IsChecked }
    try {
      [void](Update-TsConfig { param($cfg)
        $cfg.updateNotifications = $vals.u; $cfg.enabled = $vals.en; $cfg.launchAtET = $vals.l; $cfg.lastLaunchAtET = $vals.ll; $cfg.closeGiveUpAtET = $vals.g; $cfg.memoryRestartDuringSession = $vals.m
        $n = 0; if (-not [int]::TryParse($vals.ca, [ref]$n)) { throw 'Choose a shutdown delay' }; $cfg.closeAfterMinutes = $n })
      $sw.DialogResult = $true
    } catch { $f.Error.Text = ($_.Exception.Message -replace '^invalid settings: ', ''); $f.Error.Visibility = 'Visible' }
  })
  if ($NoDialog) { return $sw }
  $sw.Owner = $W; if ($sw.ShowDialog()) { Show-Message 'Settings saved.' 'ok'; Start-Refresh -Fresh }
}
# ---------- Settings > Updates ----------
# Check and download run in a background runspace (the window never freezes); a timer shows progress. Closing Settings
# cancels a download. Nothing is installed: a verified download is extracted into its own folder and you run Setup.cmd.
function Initialize-UpdateSection($f, $sw, [bool]$Focus) {
  $script:Upd = @{ Status = $(try { Get-TsUpdateStatus } catch { $null }); Phase = $null; Error = $null; Folder = $null; Job = $null; Handle = $null
    P = [hashtable]::Synchronized(@{ Received = 0L; Total = 0L; Step = ''; Cancel = $false }) }
  if ($Snapshot -and $script:FxUpdate) {   # documentation screenshots: a simulated update state
    $fu = $script:FxUpdate; $Upd.Phase = $fu.phase; $Upd.Error = $fu.error; $Upd.Folder = $fu.folder
    $Upd.P.Total = [long]$fu.total; $Upd.P.Received = [long]$fu.received; $Upd.P.Step = "$($fu.step)"
  }
  $f.UpdRepo.Add_Click({ Start-Process $TsRepoUrl })
  $f.UpdNotes.Add_Click({ Start-Process $(if ($script:Upd.Status.Latest.page) { $script:Upd.Status.Latest.page } else { "$TsRepoUrl/releases/latest" }) })
  $f.UpdCheck.Add_Click({ if ((Get-UpdPhase) -notin 'checking', 'downloading') { Start-UpdJob 'check' } })
  $f.UpdAction.Add_Click({
    $u = $script:Upd
    switch (Get-UpdPhase) {
      'ready' { Start-Process explorer.exe "/select,`"$(Join-Path $u.Folder 'Setup.cmd')`"" }
      default { if ($u.Status.Available) { Start-UpdJob 'download' } }
    }
  })
  $t = New-Object Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromMilliseconds(150); $script:UpdTimer = $t
  $t.Add_Tick({ Receive-UpdJob })
  $sw.Add_Closed({ $script:Upd.P.Cancel = $true; $script:UpdTimer.Stop() })
  Show-UpdState
  if ($Focus) { $sw.Add_ContentRendered({ $(if ($script:Sf.UpdAction.Visibility -eq 'Visible') { $script:Sf.UpdAction } else { $script:Sf.UpdCheck }).Focus() | Out-Null; $script:Sf.UpdSection.BringIntoView() }) }
}
function Get-UpdPhase { $u = $script:Upd; if ($u.Phase) { $u.Phase } elseif ($u.Status.Available) { 'available' } else { 'idle' } }
function Start-UpdJob([string]$Kind) {
  $u = $script:Upd; $u.Error = $null; $u.P.Cancel = $false; $u.P.Received = 0L; $u.P.Step = ''
  $u.Phase = if ($Kind -eq 'check') { 'checking' } else { 'downloading' }
  $ps = [powershell]::Create()
  $body = if ($Kind -eq 'check') { 'Invoke-TsUpdateCheck' } else { 'Save-TsUpdate $R $P' }
  [void]$ps.AddScript("param(`$R, `$P) . '$($PSScriptRoot -replace "'", "''")\ts-common.ps1'; $body").AddArgument($u.Status.Available).AddArgument($u.P)
  $u.Job = $ps; $u.Kind = $Kind; $u.Handle = $ps.BeginInvoke(); $script:UpdTimer.Start(); Show-UpdState
}
function Receive-UpdJob {
  $u = $script:Upd
  if ($u.Handle -and $u.Handle.IsCompleted) {
    $script:UpdTimer.Stop()
    try {
      $r = @($u.Job.EndInvoke($u.Handle))
      if ($u.Job.Streams.Error.Count) { throw $u.Job.Streams.Error[0].Exception }
      if ($u.Kind -eq 'check') { $u.Status = Get-TsUpdateStatus; $u.Phase = $null; if ($u.Status.Error) { $u.Phase = 'checkfailed' } }
      else { $u.Folder = "$($r[-1])"; $u.Phase = 'ready' }
    } catch {
      $m = "$($_.Exception.Message)"; if ($_.Exception.InnerException) { $m = "$($_.Exception.InnerException.Message)" }
      $u.Error = $m -replace '^Exception calling "EndInvoke" with "1" argument\(s\): "|"$', ''; $u.Phase = if ($u.Kind -eq 'check') { 'checkfailed' } else { 'failed' }
    } finally { $u.Job.Dispose(); $u.Job = $null; $u.Handle = $null }
  }
  Show-UpdState
}
function Show-UpdState {
  # The Updates box: installed version, then one status line and, when there is something to do, one button.
  $f = $script:Sf; $u = $script:Upd; $s = $u.Status; $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US'); $phase = Get-UpdPhase
  $av = $s.Available; $when = ''
  if ($s.CheckedAt) { $d = [datetime]$s.CheckedAt; $when = if ($d.Date -eq (Get-Date).Date) { 'today at ' + $d.ToString('h:mm tt', $ci) } else { $d.ToString('MMM d, h:mm tt', $ci) } }
  $title = ''; $tone = $Theme.Text2; $tip = $null; $sub = ''; $steps = ''; $btn = $null; $primary = $false; $checking = $false
  switch ($phase) {
    'idle' { if ($s.Error) { $title = "Couldn't check for updates"; $tone = $Theme.Warn; $sub = $s.Error }
             elseif ($s.CheckedAt) { $title = 'Up to date'; $tip = "Last checked $when" } else { $title = 'Not checked yet' } }
    'checking' { $title = 'Checking…'; $checking = $true }
    'checkfailed' { $title = "Couldn't check for updates"; $tone = $Theme.Warn; $sub = $(if ($u.Error) { $u.Error } else { $s.Error }) }
    'available' { $title = "Version $($av.version) available"; $tone = $Theme.Focus; $btn = '_Download' }
    'downloading' { $title = switch ($u.P.Step) { 'verify' { 'Verifying the download…' } 'extract' { 'Verified. Extracting…' } default { "Downloading version $($av.version)…" } } }
    'ready' { $title = 'Download verified'; $tone = $Theme.Ok; $btn = '_Open folder'; $primary = $true
      $tip = "Its SHA-256 checksum matches the one published with version $($av.version) on GitHub, so the file is complete and unchanged. A checksum doesn't by itself prove the software is safe."
      $steps = 'To install: close Trade Secrets Control, then double-click Setup.cmd in the folder that opens (already extracted for you). Your settings and activity are kept.' }
    'failed' { $title = 'Download failed'; $tone = $Theme.Fail; $sub = $u.Error; $btn = 'Try _again' }
  }
  $f.UpdInstalled.Text = "Installed: v$TsVersion"
  $f.UpdTitle.Text = $title; $f.UpdTitle.Foreground = Get-Brush $tone; $f.UpdTitle.ToolTip = $tip
  [Windows.Automation.AutomationProperties]::SetHelpText($f.UpdTitle, "$tip")
  $f.UpdSub.Text = $sub; $f.UpdSub.Visibility = if ($sub) { 'Visible' } else { 'Collapsed' }
  $f.UpdSteps.Text = $steps; $f.UpdSteps.Visibility = if ($steps) { 'Visible' } else { 'Collapsed' }
  $f.UpdAction.Visibility = if ($btn) { 'Visible' } else { 'Collapsed' }
  if ($btn) {
    $f.UpdActionText.Text = $btn; $f.UpdAction.Style = $script:Sw.FindResource($(if ($primary) { 'Primary' } else { 'Secondary' }))
    [Windows.Automation.AutomationProperties]::SetName($f.UpdAction, $(if ($phase -eq 'available') { "Download version $($av.version)" } else { $btn -replace '_', '' }))
  }
  # Busy: dimmed rather than disabled (the Quiet style's disabled look is a grey box); clicks are ignored meanwhile.
  $busy = $phase -in 'checking', 'downloading'; $f.UpdCheck.Opacity = $(if ($busy) { 0.5 } else { 1 }); $f.UpdCheck.IsHitTestVisible = -not $busy; $f.UpdCheckText.Text = if ($checking) { 'Checking…' } else { 'Check for _updates' }
  $f.UpdProgressRow.Visibility = if ($phase -eq 'downloading') { 'Visible' } else { 'Collapsed' }
  if ($phase -eq 'downloading') {
    $tot = [math]::Max([double]$u.P.Total, 1); $pct = [math]::Min(100, [math]::Floor(100 * [double]$u.P.Received / $tot))
    $f.UpdFill.Width = New-Object Windows.GridLength($pct, 'Star'); $f.UpdRest.Width = New-Object Windows.GridLength((100 - $pct), 'Star')
    $f.UpdPercent.Text = "$pct %"; [Windows.Automation.AutomationProperties]::SetName($f.UpdProgressRow, "Download $pct percent")
  }
}
function Show-Activity([switch]$NoDialog) {
  $s = Get-TsState -ReadOnly; $ci = [Globalization.CultureInfo]::GetCultureInfo('en-US'); $today = (Get-TsNowET).Date
  $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Activity - Trade Secrets Control" Width="460" SizeToContent="Height" MaxHeight="560" WindowStartupLocation="CenterOwner"
  Background="$($Theme.Bg)" FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <DockPanel Margin="18,10,18,14">
    <Grid DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <Button x:Name="Close" Style="{StaticResource Secondary}" Width="92" HorizontalAlignment="Right" Content="_Close" IsCancel="True"/>
    </Grid>
    <ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="List" Margin="0,0,6,0"/></ScrollViewer>
  </DockPanel>
</Window>
"@
  $aw = New-TscWindow $x; $list = $aw.FindName('List')
  $items = @($s.history | Where-Object { $_ -and $_.at } | Sort-Object { [datetime]$_.at } -Descending)
  if (-not $items) { $t = New-Object Windows.Controls.TextBlock; $t.Text = 'No recent activity'; $t.Foreground = Get-Brush $Theme.Text2; $t.Margin = '4,14,0,0'; [void]$list.Children.Add($t) }
  $day = $null
  for ($i = 0; $i -lt $items.Count; $i++) {
    $h = $items[$i]; $at = [datetime]$h.at
    if ($at.Date -ne $day) {
      $day = $at.Date
      $hd = New-Object Windows.Controls.TextBlock; $hd.FontSize = 12; $hd.FontWeight = 'SemiBold'; $hd.Foreground = Get-Brush $Theme.Text2; $hd.Margin = '2,14,0,4'
      $hd.Text = if ($day -eq $today) { 'Today' } elseif ($day -eq $today.AddDays(-1)) { 'Yesterday' } else { $day.ToString('dddd, MMM d', $ci) }
      [void]$list.Children.Add($hd)
    }
    # A failure counts as recovered when a later entry the same day succeeded (newest-first list: look earlier in it).
    $tone = switch ($h.outcome) { 'ok' { 'ok' } 'warn' { 'warn' } 'fail' { 'fail' } default { 'neutral' } }
    $recovered = $false
    if ($tone -eq 'fail') { for ($j = $i - 1; $j -ge 0; $j--) { $o = $items[$j]; if (([datetime]$o.at).Date -ne $day) { break }; if ($o.outcome -eq 'ok') { $recovered = $true; break } } }
    $parts = "$($h.text)" -split '(?<=[.!?:])\s+', 2
    $g = New-Object Windows.Controls.Grid; $g.Margin = '0,3,0,3'
    foreach ($w0 in '62', 'Auto', '*') { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = $w0; $g.ColumnDefinitions.Add($cd) }
    $tm = New-Object Windows.Controls.TextBlock; $tm.Text = $at.ToString('h:mm tt', $ci); $tm.FontSize = 12; $tm.Foreground = Get-Brush $Theme.Text3; $tm.Margin = '2,1,0,0'
    $ic = New-Object Windows.Controls.TextBlock; $ic.FontFamily = 'Segoe Fluent Icons, Segoe MDL2 Assets'; $ic.FontSize = 12; $ic.Margin = '0,3,10,0'
    $ic.Text = $glyph[$tone]; $ic.Foreground = Get-ToneBrush $(if ($recovered) { 'warn' } else { $tone }); [Windows.Controls.Grid]::SetColumn($ic, 1)
    $sp = New-Object Windows.Controls.StackPanel; [Windows.Controls.Grid]::SetColumn($sp, 2)
    $line = New-Object Windows.Controls.WrapPanel
    $t1 = New-Object Windows.Controls.TextBlock; $t1.Text = ($parts[0] -replace '[.:]$', ''); $t1.FontSize = 13; $t1.TextWrapping = 'Wrap'
    $t1.Foreground = Get-Brush $(if ($tone -eq 'fail' -and -not $recovered) { $Theme.Fail } else { $Theme.Text }); [void]$line.Children.Add($t1)
    if ($recovered) {
      $chip = New-Object Windows.Controls.Border; $chip.CornerRadius = 8; $chip.Padding = '7,0,7,1'; $chip.Margin = '8,1,0,0'; $chip.Background = Get-Brush $Theme.OkBg
      $ct = New-Object Windows.Controls.TextBlock; $ct.Text = 'Recovered'; $ct.FontSize = 11; $ct.Foreground = Get-ToneBrush 'ok'; $chip.Child = $ct; [void]$line.Children.Add($chip)
    }
    [void]$sp.Children.Add($line)
    if ($parts.Count -gt 1 -and $parts[1]) {
      $more = New-Object Windows.Controls.TextBlock; $more.Text = $parts[1]; $more.FontSize = 12; $more.Foreground = Get-Brush $Theme.Text2; $more.TextWrapping = 'Wrap'; $more.Margin = '0,2,0,0'; $more.Visibility = 'Collapsed'
      $tg = New-Object Windows.Controls.Primitives.ToggleButton; $tg.Style = $aw.FindResource('Ghost'); $tg.Padding = '4,1'; $tg.Margin = '-4,1,0,0'; $tg.HorizontalAlignment = 'Left'
      $tt = New-Object Windows.Controls.TextBlock; $tt.Text = 'Details'; $tt.FontSize = 11.5; $tt.Foreground = Get-Brush $Theme.Focus; $tg.Content = $tt; $tg.Tag = $more
      [Windows.Automation.AutomationProperties]::SetName($tg, 'Show details')
      $tg.Add_Checked({ param($b) $b.Tag.Visibility = 'Visible'; $b.Content.Text = 'Hide details' }); $tg.Add_Unchecked({ param($b) $b.Tag.Visibility = 'Collapsed'; $b.Content.Text = 'Details' })
      [void]$sp.Children.Add($tg); [void]$sp.Children.Add($more)
      if ($NoDialog -and -not $script:ShownOne) { $tg.IsChecked = $true; $script:ShownOne = $true }   # screenshots show one expanded entry
    }
    [void]$g.Children.Add($tm); [void]$g.Children.Add($ic); [void]$g.Children.Add($sp); [void]$list.Children.Add($g)
  }
  $script:Aw = $aw; $aw.FindName('Close').Add_Click({ $script:Aw.Close() })
  if ($NoDialog) { return $aw }
  $aw.Owner = $W; [void]$aw.ShowDialog()
}
function Format-TsPath([string]$p) {
  # Shown and copied paths use %LOCALAPPDATA% / %USERPROFILE%, so a shared report doesn't include the Windows user name.
  foreach ($v in 'LOCALAPPDATA', 'USERPROFILE') { $r = [Environment]::GetEnvironmentVariable($v)
    if ($r -and $p.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)) { return "%$v%" + $p.Substring($r.Length) } }
  $p
}
function Get-DetailsText {
  $d = $Data; $c = $d.Config; $lines = New-Object Collections.Generic.List[string]
  $add = { param($k, $v) $lines.Add(('{0,-22} {1}' -f $k, $v)) }
  & $add 'Controller version' $TsVersion
  & $add 'Data folder' (Format-TsPath $TsRoot)
  & $add 'Log file' (Format-TsPath (Get-TsLogFile))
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
function Show-Details([switch]$NoDialog, $Owner = $W) {
  $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Technical details - Trade Secrets Control" Width="640" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
  Background="$($Theme.Bg)" FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <StackPanel Margin="22,18,22,16">
    <TextBlock Text="Unofficial add-on, not affiliated with the makers of Trade Secrets. Technical information for troubleshooting." TextWrapping="Wrap" FontSize="12" Foreground="$($Theme.Text2)" Margin="0,4,0,12"/>
    <TextBox x:Name="Info" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" FontSize="12" TextWrapping="Wrap" BorderThickness="0" Padding="10,8"/>
    <Grid Margin="0,12,0,0">
      <Button x:Name="Log" Style="{StaticResource Quiet}" Margin="-15.5,0,0,0" HorizontalAlignment="Left" AutomationProperties.Name="View technical log"
        ToolTip="Opens the detailed log of the controller's actions in Notepad">
        <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource IconFont}" FontSize="12.5" Text="&#xE8A5;" Margin="0,1,7,0" VerticalAlignment="Center"/><AccessText Text="View technical _log" VerticalAlignment="Center"/></StackPanel>
      </Button>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="Copy" Style="{StaticResource Secondary}" Width="96" Content="Co_py"/>
        <Button x:Name="Close" Style="{StaticResource Secondary}" Width="96" Margin="8,0,0,0" Content="_Close" IsCancel="True"/>
      </StackPanel>
    </Grid>
  </StackPanel>
</Window>
"@
  $dw = New-TscWindow $x; $info = $dw.FindName('Info'); $info.Text = Get-DetailsText
  [Windows.Automation.AutomationProperties]::SetName($info, 'Technical details')
  $script:Dw = $dw; $script:DInfo = $info
  $dw.FindName('Copy').Add_Click({ [Windows.Clipboard]::SetText($script:DInfo.Text) })
  # No log yet: dimmed (not disabled, whose look is a grey box) and explained in the tooltip; clicking does nothing.
  $lb = $dw.FindName('Log')
  if (-not (Test-Path -LiteralPath (Get-TsLogFile))) { $lb.Opacity = 0.5; $lb.ToolTip = 'No log yet: it starts with the first start, shutdown or problem' }
  $lb.Add_Click({ $f = Get-TsLogFile; if (Test-Path -LiteralPath $f) { Start-Process notepad.exe "`"$f`"" } })
  $dw.FindName('Close').Add_Click({ $script:Dw.Close() })
  if ($NoDialog) { return $dw }
  $dw.Owner = $Owner; [void]$dw.ShowDialog()
}
$E.BtnSettings.Add_Click({ Show-Settings -Updates:($E.UpdateDot.Visibility -eq 'Visible') })   # with an update: straight to Updates
$E.BtnActivity.Add_Click({ Show-Activity })
$E.BtnLast.Add_Click({ Show-Activity })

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
  $shot = Save-Snapshot $target $SnapshotPath $SnapshotScale
  # The memory row's tooltip and screen-reader help text (tooltips aren't visible in a rendered image).
  $shot | Add-Member MemoryTip ([pscustomobject]@{ Tip = "$($E.MemoryTrack.ToolTip.Content.Text)"; Help = [Windows.Automation.AutomationProperties]::GetHelpText($E.MemoryValue); Duration = [Windows.Controls.ToolTipService]::GetShowDuration($E.MemLabel) })
  $shot | ConvertTo-Json -Compress -Depth 3
  return
}

# ---------- run ----------
$fast = New-Object Windows.Threading.DispatcherTimer; $fast.Interval = [TimeSpan]::FromMilliseconds(250)
$fast.Add_Tick({ Receive-Refresh; Receive-Operation })
$slow = New-Object Windows.Threading.DispatcherTimer; $slow.Interval = [TimeSpan]::FromSeconds(5)
$slow.Add_Tick({
  Start-Refresh
  # A click on the update notification while this window is open (see -Open): show Settings > Updates.
  $req = Join-Path $TsRoot 'open-settings.txt'
  if ((Test-Path -LiteralPath $req) -and $W.OwnedWindows.Count -eq 0) {
    Remove-Item -LiteralPath $req -Force -ErrorAction SilentlyContinue
    [void][TscWin]::ShowWindow((New-Object Windows.Interop.WindowInteropHelper $W).Handle, 9); $W.Activate() | Out-Null; Show-Settings -Updates
  }
})
# The automatic update check (at most once a day, only with update notifications on) runs in the background; the
# indicator appears with the next refresh. Its failures are kept for Settings, never shown here.
$script:UpdBg = $null
function Start-UpdateCheck {
  $script:UpdBg = [powershell]::Create()
  [void]$UpdBg.AddScript(". '$($PSScriptRoot -replace "'", "''")\ts-common.ps1'; [void](Invoke-TsUpdateCheck -IfDue)")
  [void]$UpdBg.BeginInvoke()
}
$clock = New-Object Windows.Threading.DispatcherTimer; $clock.Interval = [TimeSpan]::FromSeconds(1)
$clock.Add_Tick({ Update-Countdown })
$W.Add_Loaded({
  Start-Refresh -Fresh; $fast.Start(); $slow.Start(); $clock.Start(); $E.BtnBot.Focus() | Out-Null
  try { Start-UpdateCheck } catch { }
})
# Opened by the update notification (-Open Updates): show Settings > Updates once the window is on screen.
$W.Add_ContentRendered({ if ($Open -and -not $script:OpenDone) { $script:OpenDone = $true; Show-Settings -Updates } })
$W.Add_Closed({ $fast.Stop(); $slow.Stop(); $clock.Stop(); if ($Bg) { $Bg.Dispose() }; if ($UpdBg) { $UpdBg.Dispose() }; Exit-TsLock $UiLock })
# initial placeholder so nothing flashes empty
$E.StatusTitle.Text = 'Checking…'; $E.BotDot.Fill = Get-ToneBrush 'neutral'; $E.MemoryValue.Text = '—'; $E.BtnBot.IsEnabled = $false; $E.BtnBotText.Text = 'Start bot'; $E.BtnPauseText.Text = 'Pause schedule'
Set-WindowAppId $W 'TradeSecretsController.Control'
[void]$W.ShowDialog()
