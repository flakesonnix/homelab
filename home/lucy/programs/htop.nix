{
  lib,
  pkgs,
  wrappers,
  ...
}:
let
  settings = {
    update_processes = true;
    detailed_cpu_time = false;
    cpu_avg = true;
    delay = 15;
    tree_view = true;
    highlight_base_name = true;
    highlight_megabytes = true;
    shadow_other_users = false;
    highlight_threads = true;
    find_intervals = true;
    find_intervals_saved = 1;
    highlight_changes = true;
    highlight_changes_delay = 5;
    header_margin = true;
    expand_processe_tree = false;
    hide_kernel_threads = true;
    hide_userland_threads = true;
    ignore_older_processes = true;
    show_program_path = true;
    show_merged_command = false;
    show_decorations = true;
    show_process_command = true;
    show_cpu_frequency = true;
    show_cpu_temperature = true;
    show_cpu_usage = true;
    show_memory = true;
    show_swap = true;
    show_tasks = true;
    show_load = true;
    show_system = true;
    show_processe = true;
    show_time = true;
    show_uptime = true;
    # Default injected by HM's programs.htop module (Linux fields list);
    # kept so the generated htoprc matches the previous one exactly.
    fields = [
      0
      48
      17
      18
      38
      39
      40
      2
      46
      47
      49
      1
    ];
  };

  formatOption =
    name: value: "${name}=${if lib.isBool value then (if value then "1" else "0") else toString value}";
in
{
  home.packages = [
    (wrappers.lib.wrapPackage {
      inherit pkgs;
      package = pkgs.htop;
    })
  ];

  xdg.configFile."htop/htoprc".text =
    lib.concatStringsSep "\n" (lib.mapAttrsToList formatOption settings) + "\n";
}
