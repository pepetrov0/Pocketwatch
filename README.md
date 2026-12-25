# Pocketwatch

![WoW 3.3.5a (WotLK)](https://img.shields.io/badge/WoW-3.3.5a%20WotLK-a335ee?style=flat-square)
![Version](https://img.shields.io/badge/version-2.6.1-6f42c1?style=flat-square)

[Features](#features) • [Installation](#installation) • [Usage](#usage) • [How it works](#how-it-works) • [FAQ](#faq)

A tiny personal meter: your rolling numbers in combat, your averages after it.

**Pocketwatch** is a small World of Warcraft (WotLK 3.3.5) addon that shows your own numbers, one per cell, in a compact window while you fight. Once the fight is over the same numbers turn into averages, and hovering one ranks your class or group.

## Features

- **Live meter** – 1 to 8 cells, each showing what you pick: Damage, Useful Damage, Healing, Useful Healing, Damage Taken, Threat, Lead, ETA or Activity. Rates roll over 30 seconds; Lead is your threat lead, ETA how long until the gap closes and Activity the seconds you were active this fight
- **Switch in place** – scroll over a cell, or right-click it
- **Averages after combat** – the same window switches to your averages for the whole fight, captioned DMG, HEAL, TKN and THRT (a `u` marks the useful ones)
- **Ranking on hover** – point at a damage, healing, damage taken or threat cell for the group's top ten by average, with totals (an Activity cell ranks by active seconds, with their percentage of the fight); you are always listed. The damage tooltips also rank friendly damage, when there was any. Hold **Shift** for your class only, or **Ctrl** anywhere on the meter for the top three of everything (threat only during combat)
- **Absorbs count as healing** – shields such as Power Word: Shield and Ice Barrier are credited to the caster
- **Settings** – saved per character; the number of cells and what they show also per talent spec
- **ElvUI skin** – picks up the ElvUI look automatically when it is loaded
- **Light on resources** – a single Lua file, no dependencies

## Installation

Pocketwatch targets the WoW 3.3.5a client (interface `30300`).

1. Download the [latest release](../../releases/latest), or clone this repository.
2. Put the files in a `Pocketwatch` folder inside `Interface/AddOns`:
   ```bash
   git clone https://github.com/pepetrov0/Pocketwatch.git Pocketwatch
   ```
3. Start the client and enable **Pocketwatch** in the AddOns list (use `/reload` if you're already logged in).

```text
WoW/
└── Interface/
    └── AddOns/
        └── Pocketwatch/
            ├── Pocketwatch.toc
            └── Pocketwatch.lua
```

## Usage

The meter is shown unless you disable it or turn on Auto-hide: live numbers in combat, the last fight's averages after it. Hover a number for the ranking, in or out of combat.

### Commands

| Command | Description |
| --- | --- |
| `/pw configure` | Show the meter with sample data so you can move it and change settings; run again to leave. Combat ends it too |
| `/pw enable` | Show the meter again after disabling it |
| `/pw status` | Show the current settings |
| `/pw` | Same as `/pw status`, plus the command list |

`/pocketwatch` is the long-form alias of `/pw`.

### Settings

Scroll over a cell to switch what it shows. Right-click a cell to pick from the list, toggle configure mode, hide the meter until the next fight, or close the menu. In configure mode the menu drops the cell list (scrolling still switches cells) and sets the number of **Cells**, the **Text size** of labels and counters and **Auto-hide** (hide the meter that many seconds after a fight, until the next one; hovering the meter restarts the count; off by default), and **Disable** hides the meter and stops tracking until you type `/pw enable`. **Export** shows your settings and the current spec's cells as a text string and **Import** replaces them with a pasted one, to copy a setup between specs or characters. Right-click does nothing in combat; scrolling still works. **Useful** values leave out overkill and overheal (useful damage also friendly fire); Damage Taken always leaves out overkill. Settings from 2.4 are carried over, except the **In combat** show option (use **Auto-hide** instead); export strings from 2.4 are not accepted.

> [!TIP]
> Run `/pw configure` first: drag the meter where you want it, then right-click it to adjust everything.

## How it works

Pocketwatch reads the combat log. Your own live rates are averaged over the last 30 seconds; the averages divide each player's total by the seconds they were active (casting or attacking, shared by damage and healing; pauses of up to 5 seconds count, DoT ticks and pets do not, but what you do from a vehicle does; Activity shows these seconds), so someone who joined late is not penalized. Damage taken is divided by the seconds they were hit. A fight starts when you enter combat and lasts until nobody in the group is in combat, so dying, Feign Death or Vanish does not end it. Threat has no log event, so it is sampled once a second on your target; average TPS comes from the gains between those samples.

## FAQ

**Where are the font size settings?**
Run `/pw configure`, then right-click the meter.

**Can I see other classes?**
The ranking shows the whole group. Hold **Shift** to see only your class.

**Are settings shared between characters?**
No. They are saved per character; the cells also per talent spec.

## License

[MIT](LICENSE)
