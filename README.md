# Codewords

A local macOS helper for solving English codeword puzzles from screenshots and PDFs. Requires macOS Sequoia 15 or later.

## Run locally

Open `Codewords.xcodeproj` in Xcode and run the **Codewords** scheme. To produce a universal app for Intel and Apple silicon, build the Release configuration:

```sh
./build.sh
open .build/Build/Products/Release/Codewords.app
```

To install the Release build, quit any running copy of Codewords and run `./install.sh`. It copies the app to `/Applications` and opens it.

## Import and solve

1. Choose **Import Puzzle…** or press **⌘O**. For a multi-page PDF, choose the puzzle page.
2. Compare the preview with the source. Select a cell to edit its number or toggle whether it is blocked. Correct starter mappings below the source preview. If detection misses the grid, drag around it on the source, set the row and column counts, and choose **Rerun OCR**.
3. Choose **Start Solving**, select a cell or code, and type a letter or click a letter in the frequency panel. Use the arrow keys to move, Delete to clear a guess, and **⌘Z** or **⇧⌘Z** to undo or redo. Assigning an already guessed letter moves it to the selected code.
4. Use **Edit Imported Grid…** to fix a saved puzzle. Applying grid corrections starts a fresh undo history. Puzzles and guesses save locally in `~/Library/Application Support/Codewords`.
5. Select a puzzle, then use **File → Print Grid…** or **File → Export Grid as PDF…** to output the grid with its current letters. Use **Remove Puzzle…** from the File menu or the puzzle’s sidebar menu to move it to the Trash. The confirmation warns you if the puzzle is unfinished.

Use **File → Export Unfilled Grid as PDF…** for a print-ready copy with the code numbers, blocked cells, and original starter letters.

Import works with straight grids of 2 to 40 rows and columns. Apple Vision reads printed cells when available, with local printed-glyph matching as a fallback. Review OCR readings against the source before solving. The frequency panel compares puzzle code counts with the [Cornell English letter frequency table](https://pi.math.cornell.edu/~mec/2003-2004/cryptography/subs/frequencies.html).

## Find codeword puzzles online

Use **File → Import Daily Codeword** to fetch today’s Simply Daily Puzzles grid (UK date) and check it in Review. Importing it again opens your saved puzzle with your guesses intact.

- [Best For Puzzles — Best Daily Codeword](https://puzzles.bestforpuzzles.com/games/best-of-puzzles-codeword)
- [Simply Daily Puzzles — Daily Codeword](https://simplydailypuzzles.com/daily-codeword/)
- [Saga Magazine — Codeword](https://www.saga.co.uk/magazine/puzzles/codeword)
