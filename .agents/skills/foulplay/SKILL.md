---
name: foulplay
description: Make, change, test or publish a game for Foul Play, the app with small online games in which cheating is part of the game. Use it for everything in this project - a new game, its rules (Lua), cheats, look, pictures, lesson, films, checks, and putting it online.
---

# Make a Foul Play game

The whole way, from an idea to a finished game, is in the tool, always as new as the tool itself.
Work in the top folder of this project (it has `foulplay.json` and `games/`). Print the steps, read
all of them, and follow them in order to the end:

```bash
npx --yes foulplay guide
```

| Step | Command |
|---|---|
| 1 to 3. Set up, choose an idea, write the rules | `npx foulplay new <name>` |
| 4. The quick check, after every change | `npx foulplay check <name>` |
| 5. The full check: many random matches | `npx foulplay check <name> --full` |
| 6. Take pictures, and look at every one | `npx foulplay shots <name>` |
| 7. The picture for the home page | `npx foulplay thumb <name> --screen shots/<name>/large.png` |
| 8. The lesson, and a film for every cheat | `npx foulplay lesson <name>`, `npx foulplay cheats <name>` |
| 9. The list that says when it is done | |
| 10. Publish | only when the person asked for it |

The reference has numbered sections: `npx foulplay guide 3` prints section 3, `npx foulplay guide 3 4` two of
them. A text or a message says "GUIDE.md, section 8"? That is `npx foulplay guide 8`.

1. You can do and test all of it alone. Every command above ends by itself, opens no window, and has exit
   code 0 when all is well. Only `npx foulplay` without a word after it does not end: it is the test page, for a person.
2. To change a game that is there: read its `rules.lua`, make the change, then steps 4 to 6 and 9. New rules
   can break its lesson and films (step 8); the check says so.
3. Never edit `foulplay.json` by hand. Do not commit, push or publish unless you were asked to.
