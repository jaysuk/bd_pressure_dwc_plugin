<template>
	<v-text-field
		:model-value="draft"
		variant="outlined" density="compact" hide-details
		:inputmode="integer ? 'numeric' : 'decimal'"
		:error="focused && parsed === null"
		class="mb-2"
		@update:model-value="onInput"
		@focus="focused = true"
		@blur="onBlur"
	>
		<template v-if="help" #append-inner><HelpTip :text="help" /></template>
	</v-text-field>
</template>

<script setup lang="ts">
/**
 * Number input that keeps the typed text separate from the value, so partial input like "0." or an empty
 * field isn't rewritten while typing. Only valid, in-range numbers are emitted; leaving the field with
 * anything else restores the last good value.
 */
import { computed, ref, watch } from "vue";
import { HelpTip } from "dwc-plugin-runtime";

const props = withDefaults(defineProps<{
	modelValue: number;
	integer?: boolean;
	min?: number;
	max?: number;
	help?: string;
}>(), { integer: false, min: 0, max: Infinity, help: undefined });
const emit = defineEmits<{ "update:modelValue": [value: number] }>();

const draft   = ref(String(props.modelValue));
const focused = ref(false);

const parsed = computed<number | null>(() => {
	const text = draft.value.trim().replace(",", ".");
	const n = Number(text);
	if (text === "" || !Number.isFinite(n) || n < props.min || n > props.max) return null;
	return props.integer && !Number.isInteger(n) ? null : n;
});

function onInput(value: unknown): void {
	draft.value = String(value ?? "");
	if (parsed.value !== null && parsed.value !== props.modelValue) emit("update:modelValue", parsed.value);
}
function onBlur(): void {
	focused.value = false;
	draft.value = String(props.modelValue);
}

watch(() => props.modelValue, (v) => { if (parsed.value !== v) draft.value = String(v); });
</script>
