# Pocketwatch

![WoW 3.3.5a (WotLK)](https://img.shields.io/badge/WoW-3.3.5a%20WotLK-a335ee?style=flat-square)
![Version](https://img.shields.io/badge/version-1.1.0-6f42c1?style=flat-square)

[Features](#features) • [Installation](#installation) • [Usage](#usage) • [How it works](#how-it-works) • [FAQ](#faq)

A tiny personal meter: your rolling numbers in combat, a ranked report after it.

**Pocketwatch** is a small World of Warcraft (WotLK 3.3.5) addon that shows your own **DPS, HPS, DTPS, TPS** and **threat lead** in a compact window while you fight, then ranks the group by total and average rate once the fight is over.

## Features

- **Live meter** – a 30-second rolling DPS, HPS, DTPS and TPS, plus your threat lead and how far you are from pulling aggro; each value can be hidden
- **Ranked report** – after a fight, top five by damage, healing or damage taken, with totals and average rates
- **Class or whole group** – compare against your own class by default, or the whole group
- **Boss-only report** – show the report only after boss kills, or after any fight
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

The windows appear on their own: the live meter during combat, the report after it.

### Commands

| Command | Description |
| --- | --- |
| `/pw setup` | Open both windows with sample data so you can move them and change every setting; run again to leave |
| `/pw status` | Show the current settings |
| `/pw` | Same as `/pw status`, plus the command list |

`/pocketwatch` is the long-form alias of `/pw`.

### Settings

Settings live in right-click menus.

| Window | Menu |
| --- | --- |
| Live meter | Which values to show, how long it stays after combat, font |
| Report | What it shows (damage, healing, damage taken), whole group or your class, Close |
| Report, in setup mode | Boss kills only, how long it stays, bar gap, font |

> [!TIP]
> Run `/pw setup` first: drag the windows where you want them, then right-click them to adjust everything.

## How it works

Pocketwatch reads the combat log. Your own live rates are averaged over the last 30 seconds; the report divides each player's total by the seconds they were active, so someone who joined late is not penalized. Threat has no log event, so it is sampled once a second on your target, and only while a threat value is visible.

## FAQ

**The report doesn't appear after a fight.**
By default it shows after boss kills only. Run `/pw setup`, right-click the report and untick **Boss kills only**.

**Can I see other classes?**
Yes. Right-click the report and tick **Whole group**.

**Are settings shared between characters?**
No. They are saved per character and per talent spec.
