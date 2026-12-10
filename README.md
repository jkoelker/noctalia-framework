# Framework Laptop for Noctalia

Control Framework fan speed and battery charge limits and view hardware
diagnostics from Noctalia v5.

| Controls | Diagnostics |
| --- | --- |
| ![Battery charge limit, fan controls, and temperatures](screenshots/controls.png) | ![Battery health, capacity, and cell voltages](screenshots/diagnostics.png) |

## Install

Install [`framework_tool`](https://github.com/FrameworkComputer/framework-system),
then add this repository as a Noctalia plugin source:

```sh
noctalia msg plugins source add framework git https://github.com/jkoelker/noctalia-framework.git
noctalia msg plugins enable jkoelker/framework
noctalia msg panel-open jkoelker/framework:panel
```

For a bar shortcut, add **Framework Laptop** from the widget picker.

## Hardware access

`framework_tool` needs root to access the embedded controller and read SMBIOS
tables. Install the [Polkit policy](io.github.jkoelker.noctalia-framework.policy)
below so Noctalia can run it. If your binary is in `/usr/sbin`, adjust the
path in the policy. The plugin searches Noctalia’s `PATH` and standard
binary directories, preferring `/usr/bin` and `/usr/sbin` for Polkit and
sudo. Set **framework_tool path** in the plugin settings to override
discovery with an absolute path. With Polkit, it must match the path in
the policy.

This policy lets **any process in an active local session** run
`framework_tool` as root without a prompt, including firmware flashing.

```sh
sudo tee /usr/share/polkit-1/actions/io.github.jkoelker.noctalia-framework.policy >/dev/null <<'EOF'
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
EOF
```

Check with `pkexec --disable-internal-agent /usr/bin/framework_tool --thermal`
using the path in your policy.
Noctalia picks up the policy in **Automatic** mode. The stylus battery report
requires **Direct** or **Passwordless sudo**.

Haptic touchpad controls are shown by default on the Laptop 13 Pro. If you
installed a compatible haptic touchpad on another model, turn on **Force
enable haptic touchpad controls** in the Framework Laptop plugin settings.

## Keybinds and shortcuts

Use these commands in keybinds or launcher shortcuts.

```sh
noctalia msg panel-toggle jkoelker/framework:panel
```

```sh
noctalia msg plugin jkoelker/framework:service all charge 80
noctalia msg plugin jkoelker/framework:service all fan-duty 70
noctalia msg plugin jkoelker/framework:service all fan-rpm 3500
noctalia msg plugin jkoelker/framework:service all auto
noctalia msg plugin jkoelker/framework:service all keyboard 50
noctalia msg plugin jkoelker/framework:service all button 25
noctalia msg plugin jkoelker/framework:service all button-level auto
noctalia msg plugin jkoelker/framework:service all haptic 50
noctalia msg plugin jkoelker/framework:service all click-force medium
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
