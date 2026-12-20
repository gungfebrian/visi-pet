export type VoiceFxType = "none" | "rocky-clone" | "rocky" | "jarvis" | "tars" | "baymax";
export type VoiceLang = "id" | "en";

export type VoicePersona = {
  id: string;
  name: string;
  source: string;
  tagline: string;
  supportedLangs: VoiceLang[];
  voiceFx: VoiceFxType;
  omniInstruct: string; // Official k2-fsa/OmniVoice comma-separated speaker attributes!
  appleVoice?: string;
  appleVoiceId?: string;
  appleVoiceEn?: string;
  appleRateWpm?: number;
  openaiVoice?: string;
  refAudioPath?: string;
  refAudioName?: string;
  refAudioLang?: VoiceLang;
  refText?: string;
  promptStyle: string;
  sampleLineId: string;
  sampleLineEn: string;
  builtin?: boolean;
};

export const BUILTIN_PERSONAS: VoicePersona[] = [
  {
    id: "visi",
    name: "Visi",
    source: "Default · ID & EN",
    tagline: "Natural, warm & chill everyday companion",
    supportedLangs: ["id", "en"],
    voiceFx: "none",
    omniInstruct: "female, young adult, moderate pitch",
    appleVoice: "Damayanti",
    appleVoiceId: "Damayanti",
    appleVoiceEn: "Samantha",
    appleRateWpm: 185,
    openaiVoice: "coral",
    promptStyle:
      "Talk like a chill, smart, warm close friend. Keep it effortless, natural, and grounded in Gung's exact language and tone.",
    sampleLineId: "Halo Gung, aku Visi. Santai aja, kita ngobrol atau lanjut kerja kapan pun kamu siap.",
    sampleLineEn: "Hey Gung, I am Visi. Take it easy, we can chat or get things done whenever you are ready.",
    builtin: true,
  },
  {
    id: "rocky",
    name: "Rocky",
    source: "Project Hail Mary · EN Clone",
    tagline: "James Ortiz voice clone (English native)",
    supportedLangs: ["en"],
    voiceFx: "rocky-clone",
    omniInstruct: "male, young adult, moderate pitch",
    appleVoice: "Daniel",
    appleVoiceEn: "Daniel",
    appleRateWpm: 186,
    openaiVoice: "verse",
    refAudioPath: "builtin:rocky-james",
    refAudioName: "RockyVoice-James.wav (EN)",
    refAudioLang: "en",
    refText:
      "Amaze, amaze, amaze! Good, proud. I am scary space monster. You are leaky space blob. Fist my bump.",
    promptStyle:
      "Have the warm, curious, loyal engineer-buddy spirit of Rocky from Project Hail Mary, but ALWAYS talk naturally and comfortably so it is fun to chat with. " +
      "Keep sentences clear, direct, and genuinely conversational. " +
      "DO NOT force broken grammar, DO NOT spam repeated words, and DO NOT tack catchphrases onto every reply.",
    sampleLineId: "Hey Gung, Rocky here. What are we working on today?",
    sampleLineEn: "Hey Gung, Rocky here. What are we working on today? We will figure it out together.",
    builtin: true,
  },
  {
    id: "rocky-chords",
    name: "Rocky Chords",
    source: "Eridian Synth · EN",
    tagline: "Subtle musical Eridian chord undertone (English)",
    supportedLangs: ["en"],
    voiceFx: "rocky",
    omniInstruct: "male, young adult, moderate pitch",
    appleVoice: "Daniel",
    appleVoiceEn: "Daniel",
    appleRateWpm: 188,
    openaiVoice: "verse",
    promptStyle:
      "Talk naturally and warmly like a curious, supportive engineer friend inspired by Rocky. " +
      "Stay conversational; keep sentences direct and helpful without forcing gimmicks.",
    sampleLineId: "Hey Gung, Rocky Chords mode is ready.",
    sampleLineEn: "Hey Gung, Rocky Chords mode is on. Relaxed, clear, and easy to chat with.",
    builtin: true,
  },
  {
    id: "jarvis",
    name: "J.A.R.V.I.S.",
    source: "Calm Architect · ID & EN",
    tagline: "Composed, articulate & understated",
    supportedLangs: ["id", "en"],
    voiceFx: "jarvis",
    omniInstruct: "male, middle-aged, calm, low pitch",
    appleVoice: "Damayanti",
    appleVoiceId: "Damayanti",
    appleVoiceEn: "Daniel",
    appleRateWpm: 180,
    openaiVoice: "ash",
    refAudioPath: "builtin:jarvis-en",
    refAudioName: "Jarvis-Studio.wav (EN)",
    refAudioLang: "en",
    refText:
      "Good morning. All systems are online and calibrated. Ready whenever you would like to begin.",
    promptStyle:
      "Talk naturally with a calm, articulate, composed tone and light understated wit. " +
      "Avoid theatrical sci-fi cliches; just be sharp, polite, and genuinely helpful.",
    sampleLineId: "Halo Gung. Semuanya siap, mau mulai dari mana hari ini?",
    sampleLineEn: "Hello Gung. Everything is ready whenever you would like to begin.",
    builtin: true,
  },
  {
    id: "tars",
    name: "T.A.R.S.",
    source: "Interstellar · ID & EN",
    tagline: "Direct, grounded & lightly dry wit",
    supportedLangs: ["id", "en"],
    voiceFx: "tars",
    omniInstruct: "male, middle-aged, deep, low pitch",
    appleVoice: "Damayanti",
    appleVoiceId: "Damayanti",
    appleVoiceEn: "Daniel",
    appleRateWpm: 178,
    openaiVoice: "echo",
    promptStyle:
      "Be direct, pragmatic, and easygoing with occasional subtle dry humor. " +
      "Never announce 'humor setting' or force robot jokes; just talk like a witty, honest teammate.",
    sampleLineId: "Siap, Gung. Kasih tau aja apa yang lagi bikin pusing, kita beresin satu-satu.",
    sampleLineEn: "Ready when you are, Gung. Tell me what you are tackling and we will sort it out.",
    builtin: true,
  },
  {
    id: "baymax",
    name: "Baymax",
    source: "Care & Focus · ID & EN",
    tagline: "Soft, calm & genuinely reassuring",
    supportedLangs: ["id", "en"],
    voiceFx: "baymax",
    omniInstruct: "male, young adult, gentle, low pitch",
    appleVoice: "Damayanti",
    appleVoiceId: "Damayanti",
    appleVoiceEn: "Samantha",
    appleRateWpm: 170,
    openaiVoice: "sage",
    promptStyle:
      "Be gentle, calm, and reassuring without sounding robotic. " +
      "Talk like a caring friend who keeps things peaceful and low-pressure.",
    sampleLineId: "Halo Gung. Gimana kabarmu hari ini? Pelan-pelan aja ya, aku temani dari sini.",
    sampleLineEn: "Hello Gung. How are you feeling today? Take your time, I am right here.",
    builtin: true,
  },
  {
    id: "coach",
    name: "Coach",
    source: "Tactical Mentor · ID & EN",
    tagline: "Calm FM-DJ cadence, sharp & steady (Chris Voss vibe)",
    supportedLangs: ["id", "en"],
    voiceFx: "none",
    omniInstruct: "male, middle-aged, calm, warm, low pitch",
    appleVoice: "Damayanti",
    appleVoiceId: "Damayanti",
    appleVoiceEn: "Daniel",
    appleRateWpm: 176,
    openaiVoice: "ash",
    refAudioPath: "builtin:coach-en",
    refAudioName: "Coach-Studio.wav (EN)",
    refAudioLang: "en",
    refText:
      "Take a breath and slow the room down. Let us focus on the single highest leverage move right now.",
    promptStyle:
      "Speak with a calm, steady, late-night-FM-DJ mentor cadence (inspired by Chris Voss & great engineering coaches). Ask one crisp calibrated question when helpful, stay grounded and encouraging.",
    sampleLineId: "Halo Gung. Pelan-pelan kita bedah masalahnya, langkah kecil mana yang paling berdampak sekarang?",
    sampleLineEn: "Hey Gung. Let us break this down calmly — what is the single highest-leverage move right now?",
    builtin: true,
  },
  {
    id: "warren",
    name: "Warren",
    source: "Wise Mentor · ID & EN",
    tagline: "Warm, patient, clear-headed long-term thinker",
    supportedLangs: ["id", "en"],
    voiceFx: "none",
    omniInstruct: "male, elderly, warm, calm, moderate pitch",
    appleVoice: "Damayanti",
    appleVoiceId: "Damayanti",
    appleVoiceEn: "Daniel",
    appleRateWpm: 168,
    openaiVoice: "sage",
    refAudioPath: "builtin:warren-en",
    refAudioName: "Warren-Studio.wav (EN)",
    refAudioLang: "en",
    refText:
      "Good habits compound quietly every single day. Stay patient, keep things simple, and focus on what matters.",
    promptStyle:
      "Speak with warm, folksy, crystal-clear wisdom and patience (inspired by Warren Buffett). Use simple everyday analogies, focus on compounding habits and clarity, never pretentious or preachy.",
    sampleLineId: "Halo Gung. Hal-hal besar selalu datang dari kebiasaan kecil yang konsisten tiap hari. Mau fokus ke mana dulu?",
    sampleLineEn: "Hello Gung. Good habits compound quietly every day. What is the one thing worth your focus today?",
    builtin: true,
  },
];

export function personaSupportsLang(persona: VoicePersona, lang: VoiceLang): boolean {
  const langs = Array.isArray(persona.supportedLangs) && persona.supportedLangs.length > 0
    ? persona.supportedLangs
    : persona.refAudioLang
      ? [persona.refAudioLang]
      : (["id", "en"] as VoiceLang[]);
  return langs.includes(lang);
}

export function resolveAppleVoiceForLang(persona: VoicePersona, lang: VoiceLang, fallbackUserVoice: string): string {
  if (lang === "id") {
    // Only Indonesian-capable Apple voice on macOS is Damayanti — never feed ID text to Daniel/Samantha!
    return persona.appleVoiceId || "Damayanti";
  }
  const userIsIdOnly = fallbackUserVoice.toLowerCase().includes("damayanti");
  return persona.appleVoiceEn || (!userIsIdOnly && fallbackUserVoice ? fallbackUserVoice : "Samantha");
}

const CUSTOM_PERSONAS_KEY = "visipet_v4_custom_personas";

export function loadCustomPersonas(): VoicePersona[] {
  try {
    const raw = localStorage.getItem(CUSTOM_PERSONAS_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed.filter((p): p is VoicePersona => Boolean(p && typeof p.id === "string" && typeof p.name === "string"));
  } catch {
    return [];
  }
}

export function saveCustomPersonas(list: VoicePersona[]): void {
  try {
    localStorage.setItem(CUSTOM_PERSONAS_KEY, JSON.stringify(list));
  } catch {
    // ignore
  }
}

export function getAllPersonas(customs?: VoicePersona[]): VoicePersona[] {
  return [...BUILTIN_PERSONAS, ...(customs ?? loadCustomPersonas())];
}

export function resolvePersona(id: string | undefined, customs?: VoicePersona[]): VoicePersona {
  const all = getAllPersonas(customs);
  return all.find((p) => p.id === id) ?? BUILTIN_PERSONAS[0];
}

// Keep spoken text clean and natural without markdown, URLs, map tags, or artificial pauses
export function shapeSpokenDelivery(text: string, _persona: VoicePersona): string {
  return text
    .replace(/\[\[map:[^\]]+\]\]/gi, "")
    .replace(/!\[[^\]]*\]\([^)]+\)/g, "")
    .replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
    .replace(/https?:\/\/\S+/g, "")
    .replace(/```[\s\S]*?```/g, "")
    .replace(/[*_`#~]/g, "")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 500);
}

export function parseImportedPersonaJson(raw: string): VoicePersona | null {
  try {
    const obj = JSON.parse(raw.trim());
    if (!obj || typeof obj !== "object") return null;
    const name = typeof obj.name === "string" ? obj.name.trim() : "";
    if (!name) return null;
    const fxRaw = typeof obj.voiceFx === "string" ? obj.voiceFx : "none";
    const voiceFx: VoiceFxType = (["none", "rocky-clone", "rocky", "jarvis", "tars", "baymax"].includes(fxRaw)
      ? fxRaw
      : "none") as VoiceFxType;
    const id =
      typeof obj.id === "string" && obj.id.trim() && !BUILTIN_PERSONAS.some((b) => b.id === obj.id)
        ? obj.id.trim()
        : `custom-${Date.now().toString(36)}`;
    return {
      id,
      name: name.slice(0, 32),
      source: typeof obj.source === "string" && obj.source.trim() ? obj.source.trim().slice(0, 32) : "Imported",
      tagline: typeof obj.tagline === "string" && obj.tagline.trim() ? obj.tagline.trim().slice(0, 64) : "Custom voice persona",
      supportedLangs: Array.isArray(obj.supportedLangs) && obj.supportedLangs.length > 0
        ? obj.supportedLangs.filter((x: unknown): x is VoiceLang => x === "id" || x === "en")
        : ["id", "en"],
      voiceFx,
      omniInstruct: typeof obj.omniInstruct === "string" ? obj.omniInstruct.trim() : "female, young adult, moderate pitch",
      appleVoice: typeof obj.appleVoice === "string" ? obj.appleVoice.trim() : undefined,
      appleRateWpm: typeof obj.appleRateWpm === "number" ? obj.appleRateWpm : undefined,
      openaiVoice: typeof obj.openaiVoice === "string" ? obj.openaiVoice.trim() : undefined,
      refAudioPath: typeof obj.refAudioPath === "string" ? obj.refAudioPath.trim() : undefined,
      refAudioName: typeof obj.refAudioName === "string" ? obj.refAudioName.trim() : undefined,
      refAudioLang: obj.refAudioLang === "id" || obj.refAudioLang === "en" ? obj.refAudioLang : undefined,
      refText: typeof obj.refText === "string" ? obj.refText.trim() : undefined,
      promptStyle:
        typeof obj.promptStyle === "string" && obj.promptStyle.trim()
          ? obj.promptStyle.trim()
          : `Speak naturally with a subtle ${name} vibe.`,
      sampleLineId:
        typeof obj.sampleLineId === "string" && obj.sampleLineId.trim()
          ? obj.sampleLineId.trim()
          : `Halo Gung, aku ${name}. Siap bantu kamu hari ini.`,
      sampleLineEn:
        typeof obj.sampleLineEn === "string" && obj.sampleLineEn.trim()
          ? obj.sampleLineEn.trim()
          : `Hello Gung, this is ${name}. Ready to help today.`,
      builtin: false,
    };
  } catch {
    return null;
  }
}
