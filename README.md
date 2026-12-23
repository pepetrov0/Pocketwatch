# Pocketwatch

![WoW 3.3.5a (WotLK)](https://img.shields.io/badge/WoW-3.3.5a%20WotLK-a335ee?style=flat-square)
![Version](https://img.shields.io/badge/version-2.3.0-6f42c1?style=flat-square)

[Features](#features) • [Installation](#installation) • [Usage](#usage) • [How it works](#how-it-works) • [FAQ](#faq)

A tiny personal meter: your rolling numbers in combat, your averages after it.

**Pocketwatch** is a small World of Warcraft (WotLK 3.3.5) addon that shows your own **DPS, HPS, DTPS, TPS** and **threat lead** in a compact window while you fight. Once the fight is over the same numbers turn into averages, and hovering one ranks your class or group.

## Features

- **Live meter** – a 30-second rolling DPS, HPS, DTPS and TPS, plus your threat lead and how far you are from pulling aggro; each value can be hidden
- **Averages after combat** – the same window switches to your averages for the whole fight, captioned DMG, HEAL, TKN and THRT
- **Ranking on hover** – point at DPS, HPS, DTPS or TPS for the top ten by average, with totals; you are always listed. The damage tooltip also ranks friendly damage, when there was any. Hold **Shift** for the whole group, or **Ctrl** anywhere on the meter for the top three of everything (threat only during combat)
- **Class or whole group** – compare against your own class, or hold Shift for the whole group
- **Absorbs count as healing** – shields such as Power Word: Shield and Ice Barrier are credited to the caster
- **Per-spec settings** – each character remembers its settings per talent spec
- **ElvUI skin** – picks up the ElvUI look automatically when it is loaded
- **Light on resources** – a single Lua file, no dependencies, threat sampled only while a threat value is shown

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

The meter is always shown by default: live numbers in combat, the last fight's averages after it. Hover a number for the ranking, in or out of combat.

### Commands

| Command | Description |
| --- | --- |
| `/pw setup` | Show the meter with sample data so you can move it and change settings; run again to leave. Combat ends it too |
| `/pw status` | Show the current settings |
| `/pw` | Same as `/pw status`, plus the command list |

`/pocketwatch` is the long-form alias of `/pw`.

### Settings

Right-click the meter to choose which values to show, toggle setup mode, hide it until the next fight, or close the menu. In setup mode the same menu also sets whether overkill/overheal count, when the meter shows (**Never**, **In combat** or **Always**) and the **Text size** of labels and counters. **Export** shows the current spec's settings as a text string and **Import** replaces them with a pasted one, to copy a setup between specs or characters. Right-click does nothing in combat. Overkill and overheal are left out after every login or `/reload`; untick **Without overkill/overheal** in setup mode to count them until the next one.

> [!TIP]
> Run `/pw setup` first: drag the meter where you want it, then right-click it to adjust everything.

## How it works

Pocketwatch reads the combat log. Your own live rates are averaged over the last 30 seconds; the averages divide each player's total by the seconds they were active (casting or attacking, shared by damage and healing; pauses of up to 5 seconds count, DoT ticks and pets do not), so someone who joined late is not penalized. Damage taken is divided by the seconds they were hit. A fight starts when you enter combat and lasts until nobody in the group is in combat, so dying, Feign Death or Vanish does not end it. Threat has no log event, so it is sampled once a second on your target, and only while a threat value is visible; average TPS comes from the gains between those samples.

## FAQ

**Where are the font size settings?**
Run `/pw setup`, then right-click the meter.

**Can I see other classes?**
Yes. Hold **Shift** while hovering a number.

**Are settings shared between characters?**
No. They are saved per character and per talent spec.
