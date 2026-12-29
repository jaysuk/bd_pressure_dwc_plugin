/**
 * Static checks on the SD-card macros against RepRapFirmware 3.7.1 limits. RRF is not available in CI, so
 * these catch the mistakes that otherwise only show up on a printer.
 */
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const files = ["sd/sys", "sd/macros"].flatMap((dir) =>
	readdirSync(dir).filter((f) => f.endsWith(".g")).map((f) => join(dir, f)));

/** Strip a trailing `; comment`, ignoring semicolons inside quoted strings. */
function stripComment(line: string): string {
	let quoted = false;
	for (let i = 0; i < line.length; i++) {
		if (line[i] === '"') quoted = !quoted;
		else if (line[i] === ";" && !quoted) return line.slice(0, i);
	}
	return line;
}

describe.each(files)("%s", (file) => {
	const code = readFileSync(file, "utf8").split(/\r?\n/).map(stripComment);

	it("has no line over RRF's 255-byte G-code limit", () => {
		// MaxGCodeStringLength is 256 including the terminator and counts UTF-8 bytes
		expect(code.filter((l) => Buffer.byteLength(l.trim()) > 255)).toEqual([]);
	});

	it("has balanced quotes, braces and brackets", () => {
		for (const line of code) {
			expect((line.match(/"/g) ?? []).length % 2, line).toBe(0);
			const bare = line.replace(/"[^"]*"/g, "");
			for (const [open, close] of ["{}", "()", "[]"]) {
				expect(bare.split(open).length, line).toBe(bare.split(close).length);
			}
		}
	});

	it("does not use backslash escapes, which RRF does not support", () => {
		expect(code.filter((l) => l.includes("\\"))).toEqual([]);
	});

	it("only indents in steps of 4 spaces", () => {
		expect(code.filter((l) => l.trim() && (/^\t/.test(l) || /^ */.exec(l)![0].length % 4 !== 0))).toEqual([]);
	});

	it("only reads variables it has declared", () => {
		const declared = new Set<string>();
		for (const line of code) {
			for (const [, name] of line.replace(/"[^"]*"/g, '""').matchAll(/\bvar\.(\w+)/g)) {
				expect(declared.has(name), `${name} in: ${line}`).toBe(true);
			}
			const decl = /^\s*var (\w+)/.exec(line) ?? /\bV"(\w+)"/.exec(line);
			if (decl) declared.add(decl[1]);
		}
	});
});

describe("calibration macros", () => {
	it.each(["sd/sys/pa_calibrate.g", "sd/sys/pa_calibrate_live.g"])("%s names logs so they cannot overwrite each other", (file) => {
		// state.msUpTime alone is only 0-999
		expect(readFileSync(file, "utf8")).not.toMatch(/pa_" \^ state\.msUpTime/);
	});
});
