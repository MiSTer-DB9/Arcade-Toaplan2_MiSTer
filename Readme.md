<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Toaplan_2_Dark.png">
  <img src="Toaplan_2_Light.png" alt="Toaplan 2" height="300">
</picture>


#
|Title                                            |
|--------------|
| [**Teki Paki**](https://en.wikipedia.org/wiki/Teki_Paki) |
| [**Ghox**](https://en.wikipedia.org/wiki/Ghox) |
| [**Truxton II - Tatsujin Oh**](https://en.wikipedia.org/wiki/Truxton_II) |
| [**Pipi & Bibis - Whoopee!!**](https://en.wikipedia.org/wiki/Pipi_%26_Bibi%27s) |
| [**Snow Bros. 2 - With New Elves**](https://en.wikipedia.org/wiki/Snow_Bros._2:_With_New_Elves) |

**This core adds `[MD]` to the MRA names, allowing them be installed alongside the original versions**

## Development

This core is a ground-up build of the non-V25/non-Raizing Toaplan 2 arcade system. It's codebase is largerly based on the [RazingMD core](https://github.com/MiSTer-devel/Arcade-RaizingMD_MiSTer).

You can read an LLM-generated list of accuracy adjustments, and outstanding questions, in the [accuracy_questions.md](https://github.com/MiSTer-devel/Arcade-Toaplan2_MiSTer/blob/main/accuracy_questions.md) file.

Codex and Claude were used throughout this refactoring. If that bothers you, and you'd rather not engage with it, add this to your `downloader.ini` file under the `[mister]` category:

```ini
filter = !arcade-toaplan2
```

_If you have a board for one of the games in this core, and want to help improve it, please get in touch!_

### Save states

Standard arcade save states based on wickerwaka's [TaitoF2 core](https://github.com/MiSTer-devel/Arcade-TaitoF2_MiSTer).

### High score saving

High scores are saved automatically to `config/nvram/<MRA name>.nvm` when the OSD is opened and `Autosave Scores` is set to **ON**.

## Modules
| Module | Author | URL |
|---|---|---|
| fx68k | Jorge Cwik | https://github.com/ijor/fx68k |
| T80 | Daniel Wallner, Mike J, Sorg + more | https://github.com/MiSTer-devel/NeoGeo_MiSTer |
| IKAOPM | Sehyeon Kim | https://github.com/ika-musume/IKAOPM |
| ikautil_SDRAM | Sehyeon Kim | https://github.com/ika-musume/ikautil_SDRAM |
| JT6295 | Jose Tejada | https://github.com/jotego/jt6295 |
| opl2_fpga_MiSTer | Greg Taylor | https://github.com/gtaylormb/opl2_fpga_MiSTer |
| Save States | Martin Donlon | https://github.com/MiSTer-devel/Arcade-TaitoF2_MiSTer |

## Thanks
- Jorge Cwik, Daniel Wallner, Mike J, Sorg, Raki, JT, Greg Taylor, Wickerwaka, Zakk and everyone else who contributed code or tests for this core
- The MiSTer community who have unending tolerance for my slop

Say "Hi" to your mother for me.
