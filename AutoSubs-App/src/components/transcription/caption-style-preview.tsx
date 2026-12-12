import * as React from "react";
import { Check, ChevronsUpDown, Pause, Play, SlidersHorizontal } from "lucide-react";
import { invoke } from "@tauri-apps/api/core";
import { useTranslation } from "react-i18next";
import { usePresets } from "@/contexts/PresetsContext";
import { useSettingsStore } from "@/stores/settings-store";
import { DEFAULT_PRESET_ID } from "@/presets/built-in-presets";
import { useSubtitleDocument } from "@/contexts/SubtitleDocumentContext";
import { toast } from "sonner";
import { useCaptionPreviewStore } from "@/stores/caption-preview-store";
import { Command, CommandEmpty, CommandInput, CommandItem, CommandList } from "@/components/ui/command";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";

function channel(settings: Record<string, unknown>, name: string, fallback: number) {
  const value = settings[name];
  return typeof value === "number" ? Math.round(Math.max(0, Math.min(1, value)) * 255) : fallback;
}

function rgb(settings: Record<string, unknown>, prefix: string, fallback: [number, number, number]) {
  return `rgb(${channel(settings, `${prefix}Red`, fallback[0])}, ${channel(settings, `${prefix}Green`, fallback[1])}, ${channel(settings, `${prefix}Blue`, fallback[2])})`;
}

function hex(settings: Record<string, unknown>, prefix: string, fallback: readonly [number, number, number]) {
  return `#${["Red", "Green", "Blue"].map((part, index) => channel(settings, `${prefix}${part}`, fallback[index]).toString(16).padStart(2, "0")).join("")}`;
}

function withColor(settings: Record<string, unknown>, prefix: string, value: string) {
  return {
    ...settings,
    [`${prefix}Red`]: parseInt(value.slice(1, 3), 16) / 255,
    [`${prefix}Green`]: parseInt(value.slice(3, 5), 16) / 255,
    [`${prefix}Blue`]: parseInt(value.slice(5, 7), 16) / 255,
  };
}

interface InstalledFont { family: string; styles: string[] }

export function CaptionStylePreview() {
  const { t } = useTranslation();
  const { presets, getPreset, createPreset, updatePreset } = usePresets();
  const { subtitles } = useSubtitleDocument();
  const style = useSettingsStore((s) => s.captionStyle);
  const updateSetting = useSettingsStore((s) => s.updateSetting);
  const presetId = style.source === "autosubs" ? style.presetId : DEFAULT_PRESET_ID;
  const preset = getPreset(presetId);
  const [editing, setEditing] = React.useState(false);
  const previewDraft = useCaptionPreviewStore();
  const draft = previewDraft.presetId === presetId ? previewDraft.settings : null;
  const setDraft = (value: Record<string, unknown> | null) => previewDraft.setDraft(presetId, value);
  const [saving, setSaving] = React.useState(false);
  const [fontPickerOpen, setFontPickerOpen] = React.useState(false);
  const [installedFonts, setInstalledFonts] = React.useState<InstalledFont[]>([]);
  const [fontError, setFontError] = React.useState(false);
  const settings = draft ?? preset?.macroSettings ?? {};
  const selectedFont = String(settings.Font ?? "Arial");
  const matchingFont = installedFonts.find((font) => font.family.toLocaleLowerCase() === selectedFont.toLocaleLowerCase());
  const selectedStyle = String(settings.Style ?? "Regular");
  const fontAvailable = Boolean(matchingFont?.styles.some((name) => name.toLocaleLowerCase() === selectedStyle.toLocaleLowerCase()));
  const sample = subtitles.find((subtitle) => subtitle.text.trim())?.text ?? "Your captions look like this";
  const words = React.useMemo(() => sample.trim().split(/\s+/).slice(0, 12), [sample]);
  const [wordIndex, setWordIndex] = React.useState(0);
  const [playing, setPlaying] = React.useState(true);
  const wordMode = settings.AnimationLevel === 1;
  const fill = rgb(settings, "FillColor", [255, 255, 255]);
  const outline = settings.OutlineEnabled === 0 ? "transparent" : rgb(settings, "OutlineColor", [0, 0, 0]);
  const highlight = rgb(settings, "HighlightColor", [255, 217, 74]);
  const size = typeof settings.TextSize === "number" ? settings.TextSize : 0.07;
  const position = Array.isArray(settings.TextPosition) ? settings.TextPosition : [0.5, 0.12];
  const x = typeof position[0] === "number" ? position[0] : 0.5;
  const y = typeof position[1] === "number" ? position[1] : 0.12;

  React.useEffect(() => { setWordIndex(0); setEditing(false); }, [presetId, sample]);
  React.useEffect(() => {
    if (!editing) return;
    let active = true;
    setFontError(false);
    void invoke<InstalledFont[]>("list_installed_fonts").then((fonts) => {
      if (active) setInstalledFonts(fonts);
    }).catch(() => {
      if (active) setFontError(true);
    });
    return () => { active = false; };
  }, [editing]);
  const change = (patch: Record<string, unknown>) => setDraft({ ...settings, ...patch });
  const save = async () => {
    if (!preset || !draft || saving || !fontAvailable) return;
    setSaving(true);
    try {
      if (preset.builtIn) {
        const saved = await createPreset(`${preset.name} copy`, draft, preset.description);
        updateSetting("captionStyle", { source: "autosubs", presetId: saved.id });
      } else {
        await updatePreset(preset.id, { macroSettings: draft });
      }
      setDraft(null);
      setEditing(false);
    } catch (error) {
      toast.error(error instanceof Error ? error.message : String(error));
    } finally {
      setSaving(false);
    }
  };
  React.useEffect(() => {
    if (!playing || !wordMode || words.length < 2) return;
    const timer = window.setInterval(() => setWordIndex((index) => (index + 1) % words.length), 550);
    return () => window.clearInterval(timer);
  }, [playing, wordMode, words.length]);

  return (
    <section className="flex min-h-0 flex-1 flex-col gap-2 overflow-hidden pt-2" aria-label={t("captions.preview.title", "Caption preview")}>
      <div className="flex shrink-0 items-center justify-between gap-2 text-xs text-muted-foreground">
        <span>{t("captions.preview.title", "Caption preview")}</span>
        <span>{t("captions.preview.approximate", "App preview · Final look in Resolve")}</span>
      </div>
      <div className={editing
        ? "relative h-28 shrink-0 overflow-hidden rounded-xl border border-border bg-[#0d1422]"
        : "relative min-h-36 flex-1 overflow-hidden rounded-xl border border-border bg-[#0d1422]"}>
        <div
          className="absolute max-w-[90%] text-center font-semibold leading-tight"
          style={{
            left: `${Math.max(5, Math.min(95, x * 100))}%`,
            bottom: `${Math.max(5, Math.min(85, y * 100))}%`,
            transform: "translateX(-50%)",
            fontFamily: typeof settings.Font === "string" ? `${settings.Font}, sans-serif` : "sans-serif",
            fontWeight: /black|heavy/i.test(selectedStyle) ? 900 : /bold/i.test(selectedStyle) ? 700 : 400,
            fontStyle: /italic|oblique/i.test(selectedStyle) ? "italic" : "normal",
            fontSize: `clamp(16px, ${Math.max(3, Math.min(8, size * 70))}vw, 38px)`,
            color: fill,
            WebkitTextStroke: settings.OutlineEnabled === 0 ? undefined : `clamp(1px, ${Math.max(1, Number(settings.OutlineThickness ?? 0.05) * 20)}px, 3px) ${outline}`,
            paintOrder: "stroke fill",
            textShadow: settings.ShadowEnabled === 0 ? undefined : "2px 3px 8px #000",
          }}
        >
          {wordMode ? (
            <span key={wordIndex} className={settings.PopInEnabled === 1 ? "inline-block animate-in zoom-in-75 duration-200" : undefined}
              style={{ color: settings.HighlightEnabled === 1 ? highlight : fill }}>
              {words[wordIndex]}
            </span>
          ) : sample}
        </div>
      </div>
      <div className="flex shrink-0 items-center gap-2">
        <select
          aria-label={t("captions.preview.chooseStyle", "Choose caption style")}
          className="h-9 min-w-0 flex-1 rounded-lg border border-border bg-background px-2 text-sm"
          value={presetId}
          onChange={(event) => updateSetting("captionStyle", { source: "autosubs", presetId: event.target.value })}
        >
          {presets.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
        </select>
        <button type="button" onClick={() => setPlaying((value) => !value)}
          aria-label={playing ? t("captions.preview.pause", "Pause preview") : t("captions.preview.play", "Play preview")}
          className="flex size-9 items-center justify-center rounded-lg border border-border bg-background hover:bg-accent">
          {playing ? <Pause className="size-4" /> : <Play className="size-4" />}
        </button>
        <button type="button" onClick={() => setEditing((value) => !value)}
          aria-label={t("captions.preview.edit", "Edit preview style")}
          className="flex size-9 items-center justify-center rounded-lg border border-border bg-background hover:bg-accent">
          <SlidersHorizontal className="size-4" />
        </button>
      </div>
      {editing && (
        <div className="min-h-0 flex-1 overflow-y-auto rounded-xl border border-border bg-background p-2 text-xs">
          <div className="grid grid-cols-2 gap-2">
          <div className="col-span-2 flex flex-col gap-1">
            <span>{t("captions.preview.font", "Font")}</span>
            <Popover open={fontPickerOpen} onOpenChange={setFontPickerOpen}>
              <PopoverTrigger asChild>
                <button type="button" role="combobox" aria-expanded={fontPickerOpen}
                  className="flex h-8 w-full items-center justify-between rounded-md border border-border bg-background px-2 text-left text-sm">
                  <span className="truncate">{selectedFont}</span><ChevronsUpDown className="ml-2 size-3 shrink-0 opacity-60" />
                </button>
              </PopoverTrigger>
              <PopoverContent align="start" side="top" className="w-[--radix-popover-trigger-width] p-0">
                <Command>
                  <CommandInput placeholder={t("captions.preview.searchFont", "Search installed fonts")} />
                  <CommandList className="max-h-56">
                    <CommandEmpty>{t("captions.preview.noFonts", "No matching installed fonts")}</CommandEmpty>
                    {installedFonts.map((font) => (
                      <CommandItem key={font.family} value={font.family} onSelect={() => {
                        const nextStyle = font.styles.find((name) => name.toLocaleLowerCase() === selectedStyle.toLocaleLowerCase())
                          ?? font.styles.find((name) => name.toLocaleLowerCase() === "regular") ?? font.styles[0];
                        change({ Font: font.family, Style: nextStyle });
                        setFontPickerOpen(false);
                      }}>
                        <Check className={`size-3 ${font.family === selectedFont ? "opacity-100" : "opacity-0"}`} />
                        {font.family}
                      </CommandItem>
                    ))}
                  </CommandList>
                </Command>
              </PopoverContent>
            </Popover>
            {(fontError || (installedFonts.length > 0 && !matchingFont)) &&
              <span className="text-amber-500">{t("captions.preview.fontUnavailable", "Choose an installed font")}</span>}
          </div>
          {matchingFont && <label className="col-span-2 flex flex-col gap-1">
            {t("captions.preview.fontStyle", "Font style")}
            <select className="h-8 w-full rounded-md border border-border bg-background px-2"
              value={matchingFont.styles.find((name) => name.toLocaleLowerCase() === selectedStyle.toLocaleLowerCase()) ?? ""}
              onChange={(event) => change({ Style: event.target.value })}>
              {!fontAvailable && <option value="">{t("captions.preview.chooseFontStyle", "Choose a style")}</option>}
              {matchingFont.styles.map((name) => <option key={name} value={name}>{name}</option>)}
            </select>
          </label>}
          <label className="col-span-2 flex flex-col gap-1">
            {t("captions.preview.size", "Size")}
            <input type="range" min="0.025" max="0.15" step="0.005"
              value={Number(settings.TextSize ?? 0.07)}
              onChange={(event) => change({ TextSize: Number(event.target.value) })} />
          </label>
          {([ ["FillColor", "fill", [255,255,255]], ["OutlineColor", "outline", [0,0,0]],
            ["ShadowColor", "shadow", [0,0,0]], ["HighlightColor", "highlight", [255,217,74]] ] as const).map(([prefix, label, fallback]) => (
              <label key={prefix} className="flex min-w-0 items-center justify-between gap-1">
                <span className="truncate">{t(`captions.preview.${label}`, label)}</span>
                <input type="color" aria-label={t(`captions.preview.${label}`, label)}
                  value={hex(settings, prefix, fallback)}
                  onChange={(event) => setDraft(withColor(settings, prefix, event.target.value))} />
              </label>
            ))}
          <div className="col-span-2 flex flex-wrap justify-end gap-2">
            <button type="button" onClick={() => { setDraft(null); setEditing(false); }}
              className="rounded-md border border-border px-3 py-1.5">{t("common.cancel", "Cancel")}</button>
            <button type="button" disabled={!draft || saving || !fontAvailable} onClick={() => void save()}
              className="rounded-md bg-primary px-3 py-1.5 text-primary-foreground disabled:opacity-50">
              {preset?.builtIn ? t("captions.preview.saveCopy", "Save as new style") : t("captions.preview.save", "Save style")}
            </button>
          </div>
          </div>
        </div>
      )}
    </section>
  );
}
