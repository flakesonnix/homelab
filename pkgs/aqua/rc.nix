{
  lib,
  settings,
  commands,
}:
let
  xml = lib.escapeXML;
  action = name: ''<action name="${name}" />'';
  execute = command: ''<action name="Execute" command="${xml command}" />'';
  # Super is the desktop's Command key. Do not consume ordinary application
  # combinations such as Cmd+C/V/F/N/comma with unrelated compositor actions.
  defaults = {
    "W-space" = execute "${commands} launcher";
    "W-Return" = execute "${commands} terminal";
    "W-A-space" = execute "${commands} files";
    "W-w" = execute "${commands} close-window";
    "W-q" = execute "${commands} close-app";
    "W-Tab" = execute "${commands} next-app";
    "W-S-Tab" = execute "${commands} previous-app";
    "W-grave" = ''<action name="NextWindow" identifier="current" workspace="all" />'';
    "W-S-grave" = ''<action name="PreviousWindow" identifier="current" workspace="all" />'';
    "W-h" = execute "${commands} hide-app";
    "W-A-h" = execute "${commands} hide-others";
    "W-m" = execute "${commands} minimize-window";
    "W-C-f" = execute "${commands} toggle-fullscreen";
    "C-Left" = ''<action name="GoToDesktop" to="left" wrap="no" />'';
    "C-Right" = ''<action name="GoToDesktop" to="right" wrap="no" />'';
    "C-Up" = execute "${commands} overview";
    "W-F3" = action "ToggleShowDesktop";
    "C-F3" = execute "${commands} dock-focus";
    "W-C-q" = execute "${commands} lock";
    "W-S-q" = execute "${commands} session-menu";
    "W-A-comma" = execute "${commands} settings";
    "A-space" = ''<action name="ShowMenu" menu="client-menu" />'';
    "W-S-3" = execute "${commands} screenshot all";
    "W-S-4" = execute "${commands} screenshot area";
    "W-C-S-3" = execute "${commands} screenshot all clipboard";
    "W-C-S-4" = execute "${commands} screenshot area clipboard";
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
    lib.imap1 (i: name: {
      "C-${toString i}" = ''<action name="GoToDesktop" to="${xml name}" />'';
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
      <name>Aqua</name><icon>Aqua</icon><cornerRadius>12</cornerRadius>
      <dropShadows>yes</dropShadows>
      <titlebar><layout>close,iconify,max:</layout></titlebar>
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
    <snapping><range><inner>12</inner><outer>16</outer></range><topMaximize>no</topMaximize></snapping>
    <resize><drawContents>yes</drawContents><minimumArea>8</minimumArea></resize>
    <keyboard>
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (key: value: ''<keybind key="${xml key}">${value}</keybind>'') (
          defaults // settings.keybindings
        )
      )}
    </keyboard>
    <mouse>
      <default />
      <context name="Maximize">
        <mousebind button="Left" action="Click"><action name="ToggleFullscreen" /></mousebind>
        <mousebind button="A-Left" action="Click"><action name="ToggleMaximize" /></mousebind>
      </context>
    </mouse>
    <libinput><device category="touchpad"><tap>yes</tap><naturalScroll>yes</naturalScroll><disableWhileTyping>yes</disableWhileTyping></device></libinput>
    <windowRules>
      <windowRule type="dialog"><action name="AutoPlace" policy="center" /></windowRule>
      ${settings.windowRules}
    </windowRules>
  </labwc_config>
''
