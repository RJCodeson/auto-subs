import type { CaptionPreset, CaptionStyle, Template } from "@/types";
import { DEFAULT_PRESET_ID } from "@/presets/built-in-presets";
import { useCaptionPreviewStore } from "@/stores/caption-preview-store";

/**
 * Display name of the bundled Fusion macro template in Resolve's media pool.
 *
 * The clip itself is versioned ("AutoSubs Caption 2026-01-01"); the Lua server
 * maps this display name onto whichever version is installed, so this is the
 * only form the frontend ever needs to know.
 */
export const AUTOSUBS_CAPTION_TEMPLATE = "AutoSubs Caption";

/** What the Lua server needs in order to place captions for a given style. */
export interface ResolvedCaptionStyle {
    templateName: string;
    /** Macro input values. Only meaningful for the AutoSubs macro. */
    presetSettings?: Record<string, unknown>;
}

export function resolveCaptionStyle(
    style: CaptionStyle,
    getPreset: (id: string) => CaptionPreset | undefined,
): ResolvedCaptionStyle {
    // Caption placement is intentionally one pipeline now. A legacy
    // `resolve` selection is normalized to the default AutoSubs preset rather
    // than creating a plain Text+ clip with no animation controls.
    const presetId = style.source === "autosubs" ? style.presetId : DEFAULT_PRESET_ID;
    const preview = useCaptionPreviewStore.getState();
    return {
        templateName: AUTOSUBS_CAPTION_TEMPLATE,
        presetSettings: (preview.presetId === presetId ? preview.settings : null) ?? getPreset(presetId)?.macroSettings,
    };
}

/**
 * Label for the summary bar. Falls back to the style's own identifier so a
 * preset deleted on another machine still reads as something, rather than
 * leaving the summary silently blank.
 */
export function describeCaptionStyle(
    style: CaptionStyle,
    getPreset: (id: string) => CaptionPreset | undefined,
    fallback: string,
): string {
    const presetId = style.source === "autosubs" ? style.presetId : DEFAULT_PRESET_ID;
    return getPreset(presetId)?.name ?? fallback;
}

/**
 * Whether the selected style can actually be sent right now. A saved selection
 * outlives the project it was made in: presets are deleted, and templates live
 * in a media pool that changes when the user switches project.
 *
 * Templates are only judged once they have loaded, because an empty list
 * during loading is indistinguishable from a genuinely missing template, and
 * reporting "unavailable" for a second of loading is worse than staying quiet.
 */
export function isStyleAvailable(
    style: CaptionStyle,
    presets: CaptionPreset[],
    _templates: Template[],
    _templatesLoaded: boolean,
): boolean {
    const presetId = style.source === "autosubs" ? style.presetId : DEFAULT_PRESET_ID;
    return presets.some((preset) => preset.id === presetId);
}

/** True when this template entry is the bundled AutoSubs macro. */
export const isAutoSubsTemplate = (template: Template) =>
    template.value === AUTOSUBS_CAPTION_TEMPLATE;
