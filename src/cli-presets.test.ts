import { describe, it, expect, vi } from "vitest";
import { formatPresetList } from "./cli-presets";
import {
  PRESET_NAMES,
  PROVIDER_PRESETS,
} from "./config/provider-presets";
import { main, parseCliArgs } from "./cli";

describe("babelgate presets (v1.6 spec §3.3)", () => {
  it("presets command lists tier and docs date", async () => {
    const lines = formatPresetList(PROVIDER_PRESETS);
    expect(lines).toHaveLength(PRESET_NAMES.length);
    for (const name of PRESET_NAMES) {
      const preset = PROVIDER_PRESETS[name];
      const row = lines.find(
        (line) => line.trim().split(/\s+/)[0] === name,
      );
      expect(row, name).toBeDefined();
      expect(row, name).toContain(preset.tier);
      if (preset.api_key_env !== undefined) {
        expect(row, name).toContain(preset.api_key_env);
      }
      expect(row, name).toContain(
        `${preset.docs} (verified ${preset.verified})`,
      );
    }

    // `babelgate presets` prints the same list and exits 0.
    const printed: string[] = [];
    const spy = vi
      .spyOn(console, "log")
      .mockImplementation((line?: unknown) => {
        printed.push(String(line));
      });
    try {
      await main(["presets"]);
    } finally {
      spy.mockRestore();
    }
    expect(printed).toEqual(lines);
  });

  it("preset list rows contain only ASCII", () => {
    const lines = formatPresetList(PROVIDER_PRESETS);
    expect(lines).toHaveLength(PRESET_NAMES.length);
    for (const line of lines) {
      expect(line).toMatch(/^[\x00-\x7F]*$/);
    }
  });

  it("preset list row format is name, summary, hyphen, docs URL, verified date", () => {
    const rows = formatPresetList({
      "example-free": {
        type: "openai",
        tier: "free",
        base_url: "https://provider.example",
        api_key_env: "EXAMPLE_API_KEY",
        gaps: [],
        suggested: {
          "claude-code": "model-a",
          codex: "model-b",
        },
        docs: "https://provider.example/docs",
        verified: "2026-01-02",
      },
    });

    expect(rows).toEqual([
      "example-free (tier free, key env EXAMPLE_API_KEY, suggested model-a, model-b) - https://provider.example/docs (verified 2026-01-02)",
    ]);
  });

  it("presets is the only positional command", () => {
    expect(parseCliArgs(["presets"])).toEqual({ command: "presets" });
    expect(() => parseCliArgs(["bogus"])).toThrow(/bogus/);
    expect(() => parseCliArgs(["presets", "extra"])).toThrow(/extra/);
  });
});
