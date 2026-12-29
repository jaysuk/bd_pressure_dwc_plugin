import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { flushPromises, type VueWrapper } from "@vue/test-utils";
import { mountInDwc, resetDwc } from "dwc-plugin-test-kit";
import { reactive } from "vue";

/** Fake machine: replies per command, files on "SD", and an object model the tests drive. */
const h = vi.hoisted(() => ({
	store: null as unknown as {
		model: Record<string, unknown>;
		sent: Array<{ code: string; noWait?: boolean }>;
		uploads: string[];
		files: Record<string, string>;
		replies: Record<string, string>;
	},
}));
vi.mock("@/stores/machine", () => ({
	useMachineStore: () => ({
		get model() { return h.store.model; },
		isConnected: true,
		async sendCode(code: string, _a?: boolean, _b?: boolean, noWait?: boolean) {
			h.store.sent.push({ code, noWait });
			const key = Object.keys(h.store.replies).find((k) => code.startsWith(k));
			return key ? h.store.replies[key] : "";
		},
		async download({ filename }: { filename: string }) {
			if (!(filename in h.store.files)) throw new Error("not found");
			return h.store.files[filename];
		},
		async upload({ filename }: { filename: string }) { h.store.uploads.push(filename); },
		async getFileList() { return []; },
	}),
}));

import PaCalibrationPage from "../src/components/PaCalibrationPage.vue";
import SensorSetupTab from "../src/components/SensorSetupTab.vue";
import NumField from "../src/components/NumField.vue";
import BdPressureWidget from "../src/components/BdPressureWidget.vue";
import { ABORT_PATH, POLL_INTERVAL_MS, STATUS_PATH } from "../src/model/constants";

const LOG = "0:/sys/PA Calibration/pa_2026-01-01_120000.csv";
let wrapper: VueWrapper | null = null;

function setMacro(active: boolean): void { h.store.model.inputs = [{ name: "HTTP", inMacro: active }]; }
async function tick(n = 1): Promise<void> {
	for (let i = 0; i < n; i++) { await vi.advanceTimersByTimeAsync(POLL_INTERVAL_MS); await flushPromises(); }
}
function button(text: string) {
	const b = wrapper!.findAll("button").find((x) => x.text().includes(text));
	if (!b) throw new Error(`no button "${text}"`);
	return b;
}
async function mountPage(preset: string | null = "standard"): Promise<void> {
	h.store.model.global = new Map(preset ? [["bd_live_hotend_preset", preset]] : []);
	wrapper = mountInDwc(PaCalibrationPage) as unknown as VueWrapper;
	await flushPromises();
}
const codes = () => h.store.sent.map((s) => s.code);

beforeEach(() => {
	resetDwc();
	vi.useFakeTimers();
	h.store = reactive({
		model: { inputs: [{ name: "HTTP", inMacro: false }], tools: [{ extruders: [2] }], job: { file: { fileName: null } }, global: new Map() },
		sent: [], uploads: [], files: {}, replies: {},
	});
});
afterEach(() => { wrapper?.unmount(); wrapper = null; vi.useRealTimers(); });

describe("live run", () => {
	it("starts the macro without waiting for its reply", async () => {
		await mountPage();
		await button("Start").trigger("click");
		await flushPromises();
		const run = h.store.sent.find((s) => s.code.includes("pa_calibrate_live.g"));
		expect(run?.noWait).toBe(true);
	});

	it("does not start when RRF rejects a parameter", async () => {
		h.store.replies["set global.bd_live_tool"] = "Error: unknown global variable 'bd_live_tool'";
		await mountPage();
		await button("Start").trigger("click");
		await flushPromises();
		expect(codes().some((c) => c.includes("pa_calibrate_live.g"))).toBe(false);
		expect(wrapper!.text()).toContain("bd_globals.g");
	});

	it("cannot be started while a print job is active", async () => {
		h.store.model.job = { file: { fileName: "0:/gcodes/a.gcode" } };
		await mountPage();
		expect(button("Start").attributes("disabled")).toBeDefined();
	});

	it("abort requests the stop and stays running until the macro confirms", async () => {
		await mountPage();
		await button("Start").trigger("click");
		setMacro(true);
		expect(button("Abort").attributes("disabled")).toBeDefined(); // not before the macro reports in
		h.store.files[STATUS_PATH] = `state=running step=1 steps=50 pa=0 log=${LOG}`;
		await tick();
		await button("Abort").trigger("click");
		await flushPromises();
		expect(h.store.uploads).toEqual([ABORT_PATH]);
		expect(codes()).toContain("M108");
		expect(button("Start").attributes("disabled")).toBeDefined();
		h.store.files[STATUS_PATH] = `state=aborted steps=50 log=${LOG}`;
		await tick();
		expect(wrapper!.text()).toContain("Aborted");
		expect(button("Start").attributes("disabled")).toBeUndefined();
	});

	it("shows the macro's error message", async () => {
		await mountPage();
		await button("Start").trigger("click");
		h.store.files[STATUS_PATH] = "state=error msg=no reply from the sensor";
		await tick();
		expect(wrapper!.text()).toContain("no reply from the sensor");
	});

	it("notices when the macro dies without a final status", async () => {
		await mountPage();
		await button("Start").trigger("click");
		h.store.files[STATUS_PATH] = "state=heating";
		await tick(4);
		expect(wrapper!.text()).toContain("stopped unexpectedly");
	});

	it("resumes a run that was started before the page was opened", async () => {
		setMacro(true);
		h.store.files[STATUS_PATH] = `state=running step=7 steps=50 pa=0.03 log=${LOG}`;
		await mountPage(null);
		expect(wrapper!.text()).toContain("Step 7 / 50");
		expect(button("Start").attributes("disabled")).toBeDefined();
	});

	it("ignores a stale running status when no macro runs", async () => {
		h.store.files[STATUS_PATH] = "state=running step=7 steps=50";
		await mountPage();
		expect(button("Start").attributes("disabled")).toBeUndefined();
	});
});

describe("NumField", () => {
	it("accepts decimals typed one character at a time and reverts invalid input on blur", async () => {
		wrapper = mountInDwc(NumField, { props: { modelValue: 0.005 } }) as unknown as VueWrapper;
		const input = wrapper.find("input");
		await input.trigger("focus");
		for (const text of ["", "0", "0.", "0.0", "0.02"]) {
			await input.setValue(text);
			expect(input.element.value).toBe(text);
		}
		expect(wrapper.emitted("update:modelValue")!.at(-1)).toEqual([0.02]);
		await wrapper.setProps({ modelValue: 0.02 });
		await input.setValue("abc");
		await input.trigger("blur");
		expect(input.element.value).toBe("0.02");
	});
});

describe("SensorSetupTab", () => {
	it("reads the sensor through the macro and shows the result", async () => {
		h.store.replies['M98 P"0:/sys/bd_sensor_info.g"'] = "ver_raw=224 mode_raw=1 threshold=6";
		wrapper = mountInDwc(SensorSetupTab) as unknown as VueWrapper;
		await button("Refresh").trigger("click");
		await flushPromises();
		expect(wrapper.text()).toContain("v2.24");
		expect(wrapper.text()).toContain("threshold: 6");
	});

	it("shows errors that RRF returns as reply text", async () => {
		h.store.replies["M118"] = "Error: M118: Invalid message type";
		wrapper = mountInDwc(SensorSetupTab) as unknown as VueWrapper;
		await button("PA mode").trigger("click");
		await flushPromises();
		expect(wrapper.text()).toContain("Invalid message type");
	});

	it("sends nothing while a macro is running", async () => {
		setMacro(true);
		wrapper = mountInDwc(SensorSetupTab) as unknown as VueWrapper;
		await button("Refresh").trigger("click");
		await flushPromises();
		expect(codes()).toEqual([]);
		expect(wrapper.text()).toContain("still running");
	});
});

describe("BdPressureWidget", () => {
	it("shows live progress only while a macro runs", async () => {
		h.store.files[STATUS_PATH] = "state=running step=7 steps=50 pa=0.03";
		wrapper = mountInDwc(BdPressureWidget) as unknown as VueWrapper;
		await flushPromises();
		expect(wrapper.text()).not.toContain("Calibrating");
		setMacro(true);
		await tick();
		expect(wrapper.text()).toContain("step 7 / 50");
	});
});
