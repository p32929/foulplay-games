# The games of Foul Play

[Foul Play](https://games.fayaz.cc.cd) is an app with small online games, for 1 to 6 players, in which
cheating is part of the game. You play in the browser or on your phone, with friends or with anybody.
Every game has its own cheats: hide a trap, steal a card, turn gravity over. The others have them too.

These are the 28 games that come with it, open source. Read them, change them, or take one as the
start of your own game.

| Game | Players | What it is |
|---|---|---|
| [Bingo](games/bingo) | 2 to 6 | Stamp the numbers that are called. First full line wins |
| [Bluff](games/bluff) | 2 to 6 | Put cards face down, lie about them, and catch the liars |
| [Bomb Maze](games/bomb-maze) | 2 to 4 | Run, drop bombs, be the last one left |
| [Bonk](games/bonk) | 2 | Bonk the moles first. Never the kitten |
| [Boom Deck](games/boom-deck) | 2 to 6 | Draw a card and pray. Bombs in the deck, cheats in your pocket, last one alive wins |
| [Connect Four](games/connect-four) | 2 | Four in a row, with bombs, ice and a cannonball |
| [Dots and Boxes](games/dots-and-boxes) | 2 | Close the most boxes. Fake lines welcome |
| [Hello Colors](games/hello-colors) | 2 | Make every letter one colour first |
| [Hot Potato](games/hot-potato) | 2 to 6 | Throw the bomb on before it blows up |
| [Last Stick](games/last-stick) | 2 | Take 1 to 3 matches. The last one wins |
| [Liar's Dice](games/liars-dice) | 2 to 6 | Bluff about the dice under the cups. Last one with dice wins |
| [Lights Out](games/lights-out) | 1 | Put three houses to sleep before sunrise |
| [Ludo](games/ludo) | 2 to 4 | Roll, run home, knock them back. Load the die |
| [Memory Match](games/memory-match) | 2 | Grab the best pairs. Beware of the clown |
| [Musical Chairs](games/musical-chairs) | 2 to 6 | The music stops, grab a chair |
| [Old Maid](games/old-maid) | 2 to 6 | Pick a card, drop your pairs, and do not get stuck with the grumpy cat |
| [One Left](games/one-left) | 2 to 6 | Match the card, empty your hand, cheat your friends |
| [Paint War](games/paint-war) | 2 | Run, paint the floor, own the most of it |
| [Red Light, Green Light](games/red-light) | 2 to 6 | Run on green, stand still on red |
| [Reversi](games/reversi) | 2 | Trap discs to flip them. Paint bombs and mutiny |
| [Rock Paper Scissors](games/rock-paper-scissors) | 2 to 6 | Pick a hand, and all hands show at once. Lose and you lose a heart |
| [Sea Battle](games/sea-battle) | 2 | Hide your ships, then bomb theirs |
| [Slap](games/slap) | 2 to 6 | Slap the pile first when two cards match |
| [Snake Duel](games/snake-duel) | 2 | Eat, grow, make the other snake crash |
| [Snakes and Ladders](games/snakes-and-ladders) | 2 to 6 | Roll, pick a die, climb and dodge the snakes. First to the top wins |
| [Sumo](games/sumo) | 2 to 6 | Tap to dash. Push everybody off the ring |
| [Tank Duel](games/tank-duel) | 2 | Aim and fire together. Dodge the lava |
| [Tic Tac Toe](games/tic-tac-toe) | 2 | Three in a row, with traps, a virus and earthquakes |

## Play and change a game on your computer

You need [Node.js](https://nodejs.org) 20.11 or newer, and Git.

```bash
git clone https://github.com/p32929/foulplay-games
cd foulplay-games
npx foulplay
```

A page opens in your browser with all players side by side. Choose a game and play every seat yourself.
Your phone can join. It needs no account. The first start downloads the game server, about 55 MB, once.

Every folder in `games/` is one game:

| File | What is in it |
|---|---|
| `game.json` | Its name, colour, number of players and help text |
| `rules.lua` | The whole game in Lua: the rules, the cheats and the screen |
| `tutorial.json` | The lesson that shows how to play |
| `cheats.json` | A short film for every cheat |

Change `rules.lua` and save, and the page has your new rules. Then see if everything is right:

```bash
npx foulplay check                      # all games
npx foulplay check tic-tac-toe --full   # one game, with many random matches
```

`npx foulplay guide all` prints everything a game can do. The comments in the rules name its sections:
"GUIDE.md, section 8" is `npx foulplay guide 8`.

## Add a game of your own

Your game lives in your own GitHub repo, not in this one.

1. In a new, empty folder, run `npx foulplay new my-game`. You get a small finished game to change.
   You can also copy a game from here into its `games/` folder.
2. Change it, play it with `npx foulplay`, and run `npx foulplay check`.
3. Push the folder to a **public** repo on GitHub.
4. Paste the link of your repo once on [games.fayaz.cc.cd/add](https://games.fayaz.cc.cd/add). No login.
   After the automatic checks your game is in Foul Play. Later, only push.

An AI agent can do it too. Open your folder in Claude Code, Codex, Cursor, Gemini or another one, and say:
"Make a Foul Play game about ducks that steal bread. Use the foulplay skill."

## Licence

[MIT](LICENSE): everybody may use, change and share these games. If you copy one, keep the text of the licence with it.
The `foulplay` tool writes `foulplay.json`, so do not change that file by hand.
