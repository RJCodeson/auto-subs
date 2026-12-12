import { create } from "zustand";

export const useCaptionPreviewStore = create<{
  presetId: string | null;
  settings: Record<string, unknown> | null;
  setDraft: (presetId: string, settings: Record<string, unknown> | null) => void;
}>((set) => ({
  presetId: null,
  settings: null,
  setDraft: (presetId, settings) => set({ presetId, settings }),
}));
