/**
 * Live-run state helpers shared by the page and the widget.
 * PURE — no Vue/DWC imports.
 */
import type { StatusObj } from "./parse";

/** Status-file states during which the macro is still working. */
const ACTIVE_STATES = new Set(["starting", "heating", "priming", "warmup", "running"]);

export function isActiveState(status: StatusObj): boolean {
	return status.state !== undefined && ACTIVE_STATES.has(status.state);
}

/**
 * Whether a macro is running on DWC's own (HTTP) input channel, or null if the object model doesn't say.
 * The status file alone can't tell: it still says "running" after a reset or power loss mid-run.
 */
export function httpMacroActive(model: unknown): boolean | null {
	const inputs = (model as { inputs?: Iterable<{ name?: string; inMacro?: boolean } | null> } | undefined)?.inputs;
	if (!inputs) return null;
	for (const input of inputs) {
		if (input?.name?.toUpperCase() === "HTTP") return typeof input.inMacro === "boolean" ? input.inMacro : null;
	}
	return null;
}

/** Whether a print job is loaded and active. Calibration must never start then. */
export function isJobActive(model: unknown): boolean {
	return !!(model as { job?: { file?: { fileName?: string | null } } } | undefined)?.job?.file?.fileName;
}

/** First extruder of a tool, as the macro uses it. Falls back to 0 when the tool isn't in the object model. */
export function toolExtruder(model: unknown, tool: number): number {
	const tools = (model as { tools?: Array<{ extruders?: number[] } | null> } | undefined)?.tools;
	return tools?.[tool]?.extruders?.[0] ?? 0;
}
