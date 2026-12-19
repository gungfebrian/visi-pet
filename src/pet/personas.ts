export type VoiceFxType = "none" | "rocky-clone" | "rocky" | "jarvis" | "tars" | "baymax";

export type VoicePersona = {
  id: string;
  name: string;
  source: string;
  tagline: string;
  voiceFx: VoiceFxType;
  omniInstruct: string;
  appleVoice?: string;
  appleRateWpm?: number;
  openaiVoice?: string;
  refAudioPath?: string;
  refAudioName?: string;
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
    source: "Default",
    tagline: "Natural, warm & chill everyday companion",
    voiceFx: "none",
    omniInstruct: "warm natural conversational voice, relaxed and clear",
    appleVoice: "Damayanti",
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
    source: "Project Hail Mary · Natural",
    tagline: "Cloned Rocky voice · warm, natural engineer buddy",
    voiceFx: "rocky-clone",
    omniInstruct: "warm expressive friendly voice with natural conversational cadence",
    appleVoice: "Daniel",
    appleRateWpm: 186,
    openaiVoice: "verse",
    refAudioPath: "builtin:rocky-james",
    refAudioName: "RockyVoice-James.wav (OSS)",
    promptStyle:
      "Have the warm, curious, loyal engineer-buddy spirit of Rocky from Project Hail Mary, but ALWAYS talk naturally and comfortably so it is fun to chat with. " +
      "Keep sentences clear, direct, and genuinely conversational in whatever language Gung uses (casual Indonesian or natural English). " +
      "DO NOT force broken grammar, DO NOT spam repeated words, and DO NOT tack catchphrases onto every reply. " +
      "Only let a tiny subtle Rocky flavor slip in naturally on rare fitting moments (like an occasional warm 'amaze' or playful word repeat when genuinely excited, never forced).",
    sampleLineId: "Halo Gung, Rocky di sini. Lagi ngerjain apa sekarang? Santai aja, kita obrolin pelan-pelan.",
    sampleLineEn: "Hey Gung, Rocky here. What are we working on today? Take it easy, we will figure it out together.",
    builtin: true,
  },
  {
    id: "rocky-chords",
    name: "Rocky Chords",
    source: "lahirumaramba/rocky · Eridian Synth",
    tagline: "Subtle musical Eridian chord undertone",
    voiceFx: "rocky",
    omniInstruct: "warm friendly voice with natural expressive rhythm",
    appleVoice: "Daniel",
    appleRateWpm: 188,
    openaiVoice: "verse",
    promptStyle:
      "Talk naturally and warmly like a curious, supportive engineer friend inspired by Rocky. " +
      "Stay conversational in Gung's language; keep sentences direct and helpful without forcing gimmicks or spamming catchphrases.",
    sampleLineId: "Halo Gung, mode Rocky Chords aktif. Suaranya sekarang lebih santai dan enak diajak ngobrol.",
    sampleLineEn: "Hey Gung, Rocky Chords mode is on. Relaxed, clear, and easy to chat with.",
    builtin: true,
  },
  {
    id: "jarvis",
    name: "J.A.R.V.I.S.",
    source: "Calm Architect",
    tagline: "Composed, articulate & understated",
    voiceFx: "jarvis",
    omniInstruct: "calm articulate composed voice, natural and smooth",
    appleVoice: "Daniel",
    appleRateWpm: 180,
    openaiVoice: "ash",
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
    source: "Interstellar · Subtle",
    tagline: "Direct, grounded & lightly dry wit",
    voiceFx: "tars",
    omniInstruct: "calm grounded voice with dry natural warmth",
    appleVoice: "Daniel",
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
    source: "Care & Focus",
    tagline: "Soft, calm & genuinely reassuring",
    voiceFx: "baymax",
    omniInstruct: "soft gentle warm calm voice, natural soothing pace",
    appleVoice: "Samantha",
    appleRateWpm: 168,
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
    source: "Study & Interview",
    tagline: "Clear, practical & focused",
    voiceFx: "none",
    omniInstruct: "clear confident natural mentor voice",
    appleVoice: "Damayanti",
    appleRateWpm: 190,
    openaiVoice: "nova",
    promptStyle:
      "Be a clear, practical, encouraging engineering mentor. Keep replies crisp and natural without barking slogans.",
    sampleLineId: "Halo Gung. Mau latihan soal, review kode, atau diskusi ide hari ini?",
    sampleLineEn: "Hey Gung. Want to practice a problem, review code, or talk through an idea today?",
    builtin: true,
  },
];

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

// Keep spoken text clean and natural without artificial robotic pauses
export function shapeSpokenDelivery(text: string, _persona: VoicePersona): string {
  return text.replace(/[*_`#]/g, "").replace(/\s+/g, " ").trim().slice(0, 500);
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
      voiceFx,
      omniInstruct: typeof obj.omniInstruct === "string" ? obj.omniInstruct.trim() : "natural expressive voice",
      appleVoice: typeof obj.appleVoice === "string" ? obj.appleVoice.trim() : undefined,
      appleRateWpm: typeof obj.appleRateWpm === "number" ? obj.appleRateWpm : undefined,
      openaiVoice: typeof obj.openaiVoice === "string" ? obj.openaiVoice.trim() : undefined,
      refAudioPath: typeof obj.refAudioPath === "string" ? obj.refAudioPath.trim() : undefined,
      refAudioName: typeof obj.refAudioName === "string" ? obj.refAudioName.trim() : undefined,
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
