{
  lib,
  settings,
  commands,
}:
let
  xml = lib.escapeXML;
  action = name: ''<action name="${name}" />'';
  execute = command: ''<action name="Execute" command="${xml command}" />'';
  directions = [
    {
      keys = [
        "Left"
        "h"
      ];
      direction = "left";
      previous = true;
      x = -40;
      y = 0;
    }
    {
      keys = [
        "Right"
        "l"
      ];
      direction = "right";
      previous = false;
      x = 40;
      y = 0;
    }
    {
      keys = [
        "Up"
        "k"
      ];
      direction = "up";
      previous = true;
      x = 0;
      y = -40;
    }
    {
      keys = [
        "Down"
        "j"
      ];
      direction = "down";
      previous = false;
      x = 0;
      y = 40;
    }
  ];
  # Match p53's dwl-scroll shortcuts without depending on or changing dwl.
  # Floating-window approximations are documented in README.md.
  defaults = {
    "W-d" = execute "${commands} launcher";
    "W-Return" = execute "${commands} terminal";
    "W-e" = execute "${commands} files";
    "W-w" = action "Close";
    "A-F4" = action "Close";
    "W-Tab" = ''<action name="GoToDesktop" to="last" />'';
    "A-Tab" = action "NextWindow";
    "A-S-Tab" = action "PreviousWindow";
    "W-m" = action "Iconify";
    "W-f" = action "ToggleMaximize";
    "W-S-f" = action "ToggleFullscreen";
    "W-v" = action "UnSnap";
    "W-minus" = ''<action name="ResizeRelative" right="-100" />'';
    "W-equal" = ''<action name="ResizeRelative" right="100" />'';
    "W-c" = ''<action name="AutoPlace" policy="center" />'';
    "W-Page_Down" = ''<action name="GoToDesktop" to="right" wrap="yes" />'';
    "W-Page_Up" = ''<action name="GoToDesktop" to="left" wrap="yes" />'';
    "W-C-Escape" = execute "${commands} lock";
    "W-S-a" = execute "${commands} audio";
    "W-n" = execute "${commands} notifications";
    "W-S-v" = execute "${commands} clipboard";
    "W-comma" = execute "${commands} settings";
    "W-S-e" = action "Exit";
    "W-C-Delete" = action "Exit";
    "W-C-r" = action "Reconfigure";
    "A-space" = ''<action name="ShowMenu" menu="client-menu" />'';
    "Print" = execute "${commands} screenshot area";
    "W-S-s" = execute "${commands} screenshot area";
    "W-C-S-s" = execute "${commands} screenshot all";
    "C-Print" = execute "${commands} screenshot all";
    "W-S-p" = execute "${commands} display-power";
    "XF86AudioRaiseVolume" = execute "${commands} volume up";
    "XF86AudioLowerVolume" = execute "${commands} volume down";
    "XF86AudioMute" = execute "${commands} volume mute";
    "XF86AudioMicMute" = execute "${commands} volume mic";
    "XF86AudioPlay" = execute "${commands} media play-pause";
    "XF86AudioStop" = execute "${commands} media stop";
    "XF86AudioNext" = execute "${commands} media next";
    "XF86AudioPrev" = execute "${commands} media previous";
    "XF86MonBrightnessUp" = execute "${commands} brightness up";
    "XF86MonBrightnessDown" = execute "${commands} brightness down";
  }
  // lib.mergeAttrsList (
    lib.concatMap (
      d:
      map (key: {
        "W-${key}" = action (if d.previous then "PreviousWindowImmediate" else "NextWindowImmediate");
        "W-C-${key}" = ''<action name="MoveRelative" x="${toString d.x}" y="${toString d.y}" />'';
        "W-S-${key}" = ''<action name="FocusOutput" direction="${d.direction}" />'';
        "W-C-S-${key}" = ''<action name="MoveToOutput" direction="${d.direction}" />'';
      }) d.keys
    ) directions
  )
  // lib.mergeAttrsList (
    lib.imap1 (i: name: {
      "W-${toString i}" = ''<action name="GoToDesktop" to="${xml name}" />'';
      "W-C-${toString i}" = ''<action name="SendToDesktop" to="${xml name}" follow="no" />'';
      "W-S-${toString i}" = ''<action name="SendToDesktop" to="${xml name}" follow="no" />'';
    }) settings.workspaces
  );
in
''
  <?xml version="1.0"?>
  <labwc_config>
    <core><decoration>server</decoration><gap>10</gap><autoEnableOutputs>yes</autoEnableOutputs></core>
    <placement><policy>cascade</policy><cascadeOffset x="32" y="32" /></placement>
    <focus><followMouse>no</followMouse><raiseOnFocus>yes</raiseOnFocus></focus>
    <theme>
      <name>Aqua</name><icon>Papirus-Dark</icon><cornerRadius>10</cornerRadius>
      <dropShadows>yes</dropShadows>
      <titlebar><layout>icon:iconify,max,close</layout></titlebar>
      <font><name>${xml settings.font}</name><size>11</size></font>
      <font place="ActiveWindow"><name>${xml settings.font}</name><size>11</size><weight>semibold</weight></font>
    </theme>
    <desktops number="${toString (builtins.length settings.workspaces)}">
      <names>${lib.concatMapStrings (n: "<name>${xml n}</name>") settings.workspaces}</names>
      <popupTime>700</popupTime>
    </desktops>
    <windowSwitcher preview="yes" outlines="yes">
      <osd style="thumbnail" output="focused" />
    </windowSwitcher>
    <snapping><range><inner>12</inner><outer>16</outer></range><topMaximize>yes</topMaximize></snapping>
    <resize><drawContents>yes</drawContents><minimumArea>8</minimumArea></resize>
    <keyboard>
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (key: value: ''<keybind key="${xml key}">${value}</keybind>'') (
          defaults // settings.keybindings
        )
      )}
    </keyboard>
    <mouse><default /><context name="Frame"><mousebind button="W-Middle" action="Click"><action name="UnSnap" /></mousebind></context></mouse>
    <libinput><device category="touchpad"><tap>yes</tap><naturalScroll>yes</naturalScroll><disableWhileTyping>yes</disableWhileTyping></device></libinput>
    <windowRules>
      <windowRule type="dialog"><action name="AutoPlace" policy="center" /></windowRule>
      ${settings.windowRules}
    </windowRules>
  </labwc_config>
''
