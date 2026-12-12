import * as React from "react";
import { Check, Sparkles } from "lucide-react";
import { useTranslation } from "react-i18next";

import { Label } from "@/components/ui/label";
import { PresetGallery } from "@/components/captions/preset-gallery";
import type { CaptionPresetActions } from "@/components/captions/use-caption-presets";
import type { ResolveTemplatesState } from "@/components/captions/use-resolve-templates";
import { cn } from "@/lib/utils";
import type { CaptionPreset, CaptionStyle } from "@/types";

interface CaptionStyleSectionProps {
    captionStyle: CaptionStyle;
    presets: CaptionPresetActions;
    templates: ResolveTemplatesState;
    isConnected: boolean;
    /** Opens the Fusion editor. `null` means "start from the macro defaults". */
    onEditPreset: (preset: CaptionPreset | null) => void;
}
/**
 * The caption style picker. AutoSubs is the single placement pipeline: each
 * caption is a Text+ clip backed by the AutoSubs macro, so presets and word
 * animation always target the same Inspector controls.
 */
export function CaptionStyleSection({
    captionStyle,
    presets,
    templates,
    isConnected,
    onEditPreset,
}: CaptionStyleSectionProps) {
    const { t } = useTranslation();

    const selectAutoSubs = () => {
        if (captionStyle.source === "autosubs") return;
        const fallback = presets.presets[0];
        if (!fallback) return;
        presets.select(fallback.id);
    };

    return (
        <section className="space-y-3">
            <Label className="pl-1 text-xs text-muted-foreground">
                {t("captions.style.label")}
            </Label>

            {/* One column: the panel lives in a ~330px pane, where two cards
                side by side truncate their own titles. */}
            <div className="grid gap-2">
                <SourceCard
                    icon={<Sparkles className="size-4" />}
                    title={t("captions.style.autosubs.name")}
                    description={t("captions.style.autosubs.description")}
                    selected={captionStyle.source === "autosubs"}
                    disabled={templates.loaded && !templates.hasAutoSubsTemplate}
                    disabledReason={t("captions.style.autosubs.unavailable")}
                    onSelect={selectAutoSubs}
                />
            </div>

            <PresetGallery
                presets={presets}
                selectedPresetId={
                    captionStyle.source === "autosubs"
                        ? captionStyle.presetId
                        : presets.presets[0]?.id ?? ""
                }
                isConnected={isConnected}
                onEditPreset={onEditPreset}
            />
        </section>
    );
}
// ----------------------------------------------------------------------------

function SourceCard({
    icon,
    title,
    description,
    selected,
    disabled,
    disabledReason,
    onSelect,
}: {
    icon: React.ReactNode;
    title: string;
    description: string;
    selected: boolean;
    disabled?: boolean;
    disabledReason?: string;
    onSelect: () => void;
}) {
    return (
        <button
            type="button"
            role="radio"
            aria-checked={selected}
            disabled={disabled}
            onClick={onSelect}
            className={cn(
                "flex w-full flex-col gap-1 rounded-lg border px-3 py-2.5 text-left transition-colors",
                "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring",
                selected
                    ? "border-primary bg-primary/5"
                    : "border-border bg-background hover:bg-muted/50",
                disabled && "cursor-not-allowed opacity-60 hover:bg-background",
            )}
        >
            <span className="flex items-center gap-2 text-xs font-medium">
                <span className={cn(selected ? "text-primary" : "text-muted-foreground")}>
                    {icon}
                </span>
                <span className="min-w-0 flex-1 truncate">{title}</span>
                {selected && <Check className="size-3.5 shrink-0 text-primary" />}
            </span>
            <span className="text-xs leading-relaxed text-muted-foreground">
                {disabled && disabledReason ? disabledReason : description}
            </span>
        </button>
    );
}

