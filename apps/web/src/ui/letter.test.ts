import { describe, expect, it } from "vitest";
import { letterTintIndex, tileLetter } from "./letter";

describe("letter tiles match the apps (UrkeyKit LetterIcon)", () => {
  // The colours the Mac app draws: ScreenshotTests, 08-vault-list.
  it.each([
    ["GitHub", 1],
    ["Bank of Example", 2],
    ["Old forum", 3],
  ])("%s has tint %i", (title, index) => {
    expect(letterTintIndex(title)).toBe(index);
    expect(letterTintIndex(`  ${title.toUpperCase()} `)).toBe(index);
  });

  it.each([
    ["github", "G"],
    ["  bank of example", "B"],
    ["-- _ 7-Eleven", "7"],
    ["émile", "É"],
    ["ßtest", "S"],
    ["日本語", "日"],
    ["   ", null],
  ])("the letter of %j is %j", (title, letter) => {
    expect(tileLetter(title)).toBe(letter);
  });
});
