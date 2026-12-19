# Framework Laptop for Noctalia

Set fan speed and charge limits, adjust lighting and touch input, and
check hardware diagnostics in Noctalia v5.

| Controls | Diagnostics |
| --- | --- |
| ![Battery charge limit, fan controls, and temperatures](screenshots/controls.png) | ![Battery health, capacity, and cell voltages](screenshots/diagnostics.png) |

## Install

Install [`framework_tool`](https://github.com/FrameworkComputer/framework-system),
then enable the plugin and open its panel:

```sh
noctalia msg plugins source add framework git https://github.com/jkoelker/noctalia-framework.git
noctalia msg plugins enable jkoelker/framework
noctalia msg panel-open jkoelker/framework:panel
```

For a bar shortcut, select **Framework Laptop** in the widget picker.
Left-click it to toggle the panel or right-click to refresh. The bar shows
the fastest measured fan and the charge limit, not the current battery
level. Hover for individual readings and the last update time.

## Controls and diagnostics

- **Cooling:** On a Laptop 16, select **All fans**, **Left Fan** or
  **Right Fan**. With three or more reported fans, use the target menu.
  **Auto** restores firmware control for the selected fan; **Restore
  automatic control · all fans** resets every fan. Use `framework_tool`
  0.6.7 or newer for indexed Auto. RPM is measured; the last requested
  setting is not a reading of the firmware's current mode.
- **Lighting:** The Laptop 16's USB keyboard isn't controlled by the EC.
  Laptop 12 keyboard lighting requires the backlit second-generation
  input deck. Older power-button firmware reports brightness but not
  the selected preset and doesn't support custom percentages.
- **Diagnostics:** Use the dropdown to switch between reports for your
  model. Switch to **Raw output** to copy the report. Pause to inspect
  a snapshot. Stylus battery requires a manual refresh. The Laptop 16
  expansion GPU report uses NVIDIA's driver; it cannot report AMD GPUs.
- **Framework Desktop:** Cooling uses the reported fan channels.
  Laptop battery, lighting and input controls are omitted.

## Hardware access

`framework_tool` needs root to access the embedded controller and read
SMBIOS tables. **Automatic** uses Polkit when the policy is installed and
`pkexec` is available. Otherwise it runs the tool directly. The stylus
battery report requires **Direct** or **Passwordless sudo**.

The plugin searches Noctalia’s `PATH` and standard binary directories,
preferring `/usr/bin` and `/usr/sbin` when using Polkit or sudo. To use a
different binary, set **framework_tool path** to its absolute path.

### Polkit

The [Polkit policy](#polkit-policy) lets
**any process in an active local session** run all `framework_tool` commands
as root without a prompt, including firmware flashing.

If the plugin uses a path other than `/usr/bin/framework_tool`, update the
path in both the policy and the `pkexec` command. From the repository root:

```sh
sudo install -m 0644 io.github.jkoelker.noctalia-framework.policy /usr/share/polkit-1/actions/
pkexec --disable-internal-agent /usr/bin/framework_tool --thermal
```

## Haptic touchpad

The Laptop 13 Pro and systems with its detected haptic touchpad show
haptic controls by default. For another compatible touchpad, turn on
**Force enable haptic touchpad controls** in the plugin settings. The
touchpad does not report its settings; the panel shows the last successful
request for each control, or the factory default before the first change.

## Touchscreen

On both the Laptop 12 and 13 Pro, **Touchscreen default** applies when the
plugin starts or you change the setting. Choose **Off** or **On** for a
fixed default, **Remember last choice** to restore your last successful
panel or keybind change, or **Leave unchanged** to keep the system state.

- **Laptop 12:** `framework_tool --touchscreen-enable` needs no udev rule.
  Neither button is highlighted because the tool can’t read the current state.
- **Laptop 13 Pro:** **Controls → Touchscreen** highlights the current state.
  The plugin also reapplies the default when the touchscreen reconnects.

### Touchscreen permissions

Check `udevadm --version` to choose a rule. Both grant the `video` group
write access to the touchscreen’s `inhibited` setting, not to raw input events.

- **systemd 260 or later:** Use the [included rule](#udev-rule-for-systemd-260-or-later).
  It matches only internal touchscreens.
- **Before systemd 260:** Save the [alternative rule](#udev-rule-for-older-systems)
  as `99-framework-touchscreen.rules`. It also grants access to **external
  touchscreens**, though the plugin only controls the built-in touchscreen.

From the directory containing the rule:

```sh
sudo install -m 0644 99-framework-touchscreen.rules /etc/udev/rules.d/
sudo udevadm control --reload
sudo udevadm trigger --action=change --subsystem-match=input \
  --attr-match=inhibited --property-match=ID_INPUT_TOUCHSCREEN=1
```

If `id -Gn` doesn’t list `video`, run `sudo usermod -aG video "$(id -un)"`
and log out and back in. Membership may also grant access to other video devices.

## Keybinds and shortcuts

```sh
noctalia msg panel-toggle jkoelker/framework:panel
noctalia msg plugin jkoelker/framework:service all charge 80

noctalia msg plugin jkoelker/framework:service all fan-duty 70
noctalia msg plugin jkoelker/framework:service all fan-rpm 3500
noctalia msg plugin jkoelker/framework:service all auto

noctalia msg plugin jkoelker/framework:service all keyboard 50
noctalia msg plugin jkoelker/framework:service all button 25
noctalia msg plugin jkoelker/framework:service all button-level auto

noctalia msg plugin jkoelker/framework:service all touchscreen off
noctalia msg plugin jkoelker/framework:service all touchscreen on
noctalia msg plugin jkoelker/framework:service all haptic 50
noctalia msg plugin jkoelker/framework:service all click-force medium
```

## Permission files

### Polkit policy

[`io.github.jkoelker.noctalia-framework.policy`](io.github.jkoelker.noctalia-framework.policy)

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
  "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
<policyconfig>
  <action id="io.github.jkoelker.noctalia-framework.run">
    <description>Run Framework hardware commands</description>
    <message>Authorization is required to run framework_tool as root</message>
    <defaults>
      <allow_any>no</allow_any>
      <allow_inactive>no</allow_inactive>
      <allow_active>yes</allow_active>
    </defaults>
    <annotate key="org.freedesktop.policykit.exec.path">/usr/bin/framework_tool</annotate>
  </action>
</policyconfig>
```

### udev rule for systemd 260 or later

[`99-framework-touchscreen.rules`](99-framework-touchscreen.rules)

```udev
ACTION=="add|change", SUBSYSTEM=="input", \
  ENV{ID_INPUT_TOUCHSCREEN}=="1", ENV{ID_INTEGRATION}=="internal", \
  TEST=="inhibited", \
  RUN+="/usr/bin/chgrp video /sys%p/inhibited", \
  RUN+="/usr/bin/chmod g+w /sys%p/inhibited"
```

### udev rule for older systems

This version omits [`ID_INTEGRATION`](https://github.com/systemd/systemd/releases/tag/v260),
which systemd introduced in version 260.

```udev
ACTION=="add|change", SUBSYSTEM=="input", \
  ENV{ID_INPUT_TOUCHSCREEN}=="1", TEST=="inhibited", \
  RUN+="/usr/bin/chgrp video /sys%p/inhibited", \
  RUN+="/usr/bin/chmod g+w /sys%p/inhibited"
```

## Thermal sensor sources

| Model | Source |
| --- | --- |
| Laptop 12 | [Sunflower and Dahlia](https://github.com/FrameworkComputer/EmbeddedController/blob/888bcd7632de0c367b426ef5153ef1e0a8416a53/zephyr/program/framework/laptop12/overlay.dtsi#L13-L68) |
| Laptop 13, Intel 11th–13th Gen | [HX20](https://github.com/FrameworkComputer/EmbeddedController/blob/f6620a8200e8d1b349078710b271540b5b8a1a18/board/hx20/board.c#L927-L960), [HX30](https://github.com/FrameworkComputer/EmbeddedController/blob/f6620a8200e8d1b349078710b271540b5b8a1a18/board/hx30/board.c#L1006-L1038) |
| Laptop 13 and 13 Pro, AMD | [Azalea](https://github.com/FrameworkComputer/EmbeddedController/blob/e0a4f22b4d3c39072c0ee83a8b08b9badfa27cf5/zephyr/program/framework/azalea/i2c.dtsi#L152-L176), [Lilac](https://github.com/FrameworkComputer/EmbeddedController/blob/fdbf54948b5ca5e1e3eb79b92f76d68f3f7d6f65/zephyr/program/framework/azalea/i2c.dtsi#L152-L176), [13 Pro BIOS](https://resources.frame.work/downloads/laptop-13-pro/amd-ryzen-ai-300-series/4.02/) |
| Laptop 13 and 13 Pro, Intel Core Ultra | [Marigold](https://github.com/FrameworkComputer/EmbeddedController/blob/96de33d9d4bfebdac7e912a153029cd59f373917/zephyr/program/framework/marigold/overlay.dtsi#L14-L66), [Sakura](https://github.com/FrameworkComputer/EmbeddedController/blob/fe201601b6b9809f7c74685bf1f209ef6f7ffde8/zephyr/program/framework/sakura/project.overlay#L68-L116) |
| Laptop 16 | [Lotus and Tulip](https://github.com/FrameworkComputer/EmbeddedController/blob/d229205586aaeb1ee0e80b48c87f70b3dd58c21b/zephyr/program/framework/lotus/i2c.dtsi), [older GPU sensor ID](https://github.com/FrameworkComputer/EmbeddedController/blob/e0a4f22b4d3c39072c0ee83a8b08b9badfa27cf5/zephyr/program/framework/lotus/i2c.dtsi#L177-L181) |
| Desktop | [Dogwood](https://github.com/FrameworkComputer/EmbeddedController/blob/a4ef660f4dd00b8b9cc87a64f19256411b7e3d73/zephyr/program/framework/dogwood/i2c.dtsi#L109-L138), [Yucca BIOS](https://resources.frame.work/downloads/desktop/amd-ryzen-ai-max-400/3.00/) |
| Chromebook Edition | [Banshee](https://github.com/FrameworkComputer/EmbeddedController/blob/20f7f95bf03ee8e0c31f1002c7ce1b4836b389d8/board/banshee/sensors.c#L88-L110) |
