/**
 * CSV / status parsing for PA Calibration logs.
 * PURE — no Vue/DWC imports.
 */

export interface LogRow {
	iter: number;
	pa: number;
	res: number;
	lk: number;
	rk: number;
	Hk: number;
	Ha: number;
}

export interface LogMeta {
	date?: string;
	rrf_version?: string;
	bd_version?: string;
	mode?: string;
	nozzle_temp?: string;
	pa_start?: string;
	pa_step?: string;
	steps?: string;
	hotend_preset?: string;
	extruder?: string;
	[key: string]: string | undefined;
}

export interface ParseCSVResult {
	rows: LogRow[];
	meta: LogMeta;
	error?: string;
}

export interface StatusObj {
	state?: string;
	step?: number;
	steps?: number;
	warmup?: number;
	pa?: number;
	best_pa?: number;
	best_res?: number;
	log?: string;
	msg?: string;
	[key: string]: string | number | undefined;
}

/**
 * Parse "key=value key=value ..." lines written by the macro into a typed status object. `log` and `msg` are
 * always written last and can contain spaces (the log folder does), so they take the rest of the line.
 */
export function parseStatus(text: string): StatusObj {
	const obj: Record<string, string | number | undefined> = {};
	const tail = /(?:^|\s)(log|msg)=(.*)$/m.exec(text);
	if (tail) obj[tail[1]] = tail[2].trim();
	for (const pair of (tail ? text.slice(0, tail.index) : text).trim().split(/\s+/)) {
		const eq = pair.indexOf("=");
		if (eq > 0) obj[pair.slice(0, eq)] = pair.slice(eq + 1);
	}
	if (obj.step     !== undefined) obj.step     = parseInt(obj.step     as string);
	if (obj.steps    !== undefined) obj.steps    = parseInt(obj.steps    as string);
	if (obj.warmup   !== undefined) obj.warmup   = parseInt(obj.warmup   as string);
	if (obj.pa       !== undefined) obj.pa       = parseFloat(obj.pa     as string);
	if (obj.best_pa  !== undefined) obj.best_pa  = parseFloat(obj.best_pa as string);
	if (obj.best_res !== undefined) obj.best_res = parseInt(obj.best_res  as string);
	return obj as StatusObj;
}

/** Parse the header line plus data lines into rows. Incomplete lines (e.g. one still being written) are dropped. */
function parseRows(lines: string[]): LogRow[] {
	if (!lines.length) return [];
	const header = lines[0].split(",").map((h) => h.trim());
	const cols = ["iter", "pa", "res", "lk", "rk", "Hk", "Ha"].map((name) => header.indexOf(name));
	if (cols.includes(-1)) return [];
	const rows: LogRow[] = [];
	for (const line of lines.slice(1)) {
		const parts = line.split(",");
		const [iter, pa, res, lk, rk, Hk, Ha] = cols.map((c) => parseFloat(parts[c]));
		const row = { iter, pa, res, lk, rk, Hk, Ha };
		if (Object.values(row).every(Number.isFinite)) rows.push(row);
	}
	return rows;
}

/** Parse a raw text blob into LogRow[]. Skips comment lines. */
export function parseLogRows(text: string): LogRow[] {
	return parseRows(text.split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#")));
}

/** Full CSV parser: extracts # comment metadata and data rows. Returns error string if unusable. */
export function parseCSV(text: string): ParseCSVResult {
	const meta: LogMeta = {};
	const dataLines: string[] = [];
	for (const raw of text.split("\n")) {
		const line = raw.trim();
		if (!line) continue;
		if (line.startsWith("#")) {
			const content = line.replace(/^#+\s*/, "");
			if (content.includes("=")) {
				for (const [, k, v] of content.matchAll(/(\w+)=([^\s]+)/g)) {
					meta[k] = v;
				}
			}
			continue;
		}
		dataLines.push(line);
	}
	if (!dataLines.length) return { rows: [], meta, error: "File is empty" };
	const rows = parseRows(dataLines);
	if (!rows.length) return { rows, meta, error: "No valid data rows found" };
	return { rows, meta };
}
