import { useState } from "react";

// Authentic Brand & Native macOS App Assets for VisiPet.
// - Automatically serves real Retina PNG app icons from macOS (`/app-icon/<key>.png`) for installed apps
//   (Notion, Calendar with live date, WhatsApp, Safari, ChatGPT, Spotify, Apple Music, Obsidian, Cursor, etc.).
// - Seamlessly falls back to hand-crafted full-color authentic brand SVGs for cloud/web services & MCPs
//   (GitHub Octocat, YouTube, Google Calendar/Drive/Docs, Canva, Playwright, Context7, Claude, Gemini, etc.).

const NATIVE_ICON_KEYS = new Set([
  "notion",
  "calendar",
  "whatsapp",
  "safari",
  "chrome",
  "brave",
  "arc",
  "chatgpt",
  "gpt",
  "codex",
  "spotify",
  "music",
  "apple-music",
  "cursor",
  "obsidian",
  "discord",
  "antigravity",
  "gemini",
  "finder",
  "filesystem",
  "terminal",
  "notes",
  "claude",
  "figma",
  "slack",
]);

export function resolveBrandKey(rawName: string): string {
  const s = rawName.trim().toLowerCase();
  if (!s) return "mcp";
  if (s.includes("notion")) return "notion";
  if (s.includes("gcalendar") || s.includes("google calendar") || s.includes("google-calendar")) return "gcalendar";
  if (s.includes("gdrive") || s.includes("google drive") || s.includes("google-drive")) return "gdrive";
  if (s.includes("gdocs") || s.includes("google docs") || s.includes("google-docs")) return "gdocs";
  if (s.includes("calendar")) return "calendar";
  if (s.includes("whatsapp")) return "whatsapp";
  if (s.includes("safari")) return "safari";
  if (s.includes("chrome-devtools") || s.includes("chrome")) return "chrome";
  if (s.includes("brave")) return "brave";
  if (s.includes("arc")) return "arc";
  if (s.includes("youtube")) return "youtube";
  if (s.includes("spotify")) return "spotify";
  if (s.includes("apple music") || s === "music" || s === "apple-music") return "music";
  if (s.includes("github")) return "github";
  if (s.includes("chatgpt") || s.includes("codex") || s === "gpt" || s.includes("openai")) return "gpt";
  if (s.includes("canva")) return "canva";
  if (s.includes("playwright")) return "playwright";
  if (s.includes("obsidian")) return "obsidian";
  if (s.includes("context7")) return "context7";
  if (s.includes("screenpipe")) return "screenpipe";
  if (s.includes("fetch")) return "fetch";
  if (s.includes("memory")) return "memory";
  if (s.includes("filesystem") || s.includes("files")) return "filesystem";
  if (s.includes("mobilebuild") || s.includes("xcode")) return "mobilebuild";
  if (s.includes("claude")) return "claude";
  if (s.includes("antigravity") || s.includes("gemini")) return "gemini";
  if (s.includes("cursor")) return "cursor";
  if (s.includes("discord")) return "discord";
  if (s.includes("figma")) return "figma";
  if (s.includes("slack")) return "slack";
  if (s.includes("shortcut")) return "shortcut";
  return "mcp";
}

function BrandFallbackSvg({ id, size }: { id: string; size: number }) {
  switch (id) {
    case "notion":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#FFFFFF" />
          <path
            d="M5.8 6.4c.5.4.7.4 1.7.3l9.2-.6c.2 0 0-.2-.1-.2l-1.5-1.1c-.4-.3-.9-.6-1.9-.5L4.7 5c-.3 0-.4.2-.2.4l1.3 1zm.6 2.1v9.7c0 .5.3.7.8.7l10.2-.6c.5 0 .6-.3.6-.8V7.9c0-.4-.2-.6-.5-.6l-10.6.6c-.4 0-.5.2-.5.6zm9.9.5c.1.3 0 .6-.3.6l-.5.1v7.2c-.4.2-.8.4-1.2.4-.5 0-.7-.2-1.1-.8l-3.3-5.2v5l1 .2s0 .6-.8.6l-2.3.1c-.1-.1 0-.5.2-.5l.6-.2V9.8l-.8-.1c-.1-.3.1-.7.6-.7l2.5-.1 3.4 5.3V9.5l-.9-.1c-.1-.4.2-.6.5-.7l2.4-.2z"
            fill="#111111"
          />
        </svg>
      );

    case "gcalendar":
    case "calendar":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#FFFFFF" />
          <path d="M5.5 5.5h13v13h-13z" fill="#FFFFFF" />
          <path d="M18.5 5.5H15v3.5h3.5V5.5z" fill="#1967D2" />
          <path d="M5.5 5.5H15v3.5H5.5V5.5z" fill="#4285F4" />
          <path d="M18.5 9H15v6h3.5V9z" fill="#FBBC04" />
          <path d="M5.5 15H15v3.5H5.5V15z" fill="#34A853" />
          <path d="M15 15h3.5L15 18.5V15z" fill="#EA4335" />
          <text x="12" y="14.2" textAnchor="middle" fill="#1A73E8" fontSize="6.6" fontWeight="700" fontFamily="-apple-system, sans-serif">
            {new Date().getDate()}
          </text>
        </svg>
      );

    case "gdrive":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#FFFFFF" />
          <path d="M8.6 5.2h6.8l4.9 8.5-3.4 5.1H7.1l-3.4-5.1 4.9-8.5z" fill="#FFFFFF" />
          <path d="M8.7 5.3l3.3 5.8-4.9 8.4-3.3-5.7 4.9-8.5z" fill="#0F9D58" />
          <path d="M15.3 5.3H8.7l6.6 11.4h6.6l-6.6-11.4z" fill="#F4B400" />
          <path d="M7.1 19.5h9.8l3.4-5.8H10.5l-3.4 5.8z" fill="#4285F4" />
        </svg>
      );

    case "gdocs":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#2684FC" />
          <path d="M7 5.5h6.5L17.5 9.5v9a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1v-12a1 1 0 0 1 1-1z" fill="#FFFFFF" />
          <path d="M13.5 5.5v4h4l-4-4z" fill="#B3D4FF" />
          <path d="M8.5 12h7M8.5 14.5h7M8.5 17h4.5" stroke="#2684FC" strokeWidth="1.4" strokeLinecap="round" />
        </svg>
      );

    case "whatsapp":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#25D366" />
          <path
            d="M12.1 5.2a6.7 6.7 0 0 0-5.8 10.1l-.8 3 3.1-.8a6.7 6.7 0 1 0 3.5-12.3zm3.9 9.4c-.2.5-.9.9-1.5 1-.4.1-.9.1-2.8-.6-2.4-1-3.9-3.4-4-3.6-.1-.2-1-1.3-1-2.5s.6-1.8.8-2c.2-.2.5-.3.7-.3h.5c.2 0 .4 0 .6.5.2.5.7 1.8.8 1.9.1.1.1.3 0 .5-.1.2-.2.3-.3.5-.1.1-.3.3-.4.4-.1.1-.3.3-.1.6.2.3.7 1.2 1.6 1.9 1.1.9 2 1.2 2.3 1.3.3.1.5.1.6-.1.2-.2.7-.8.9-1.1.2-.3.4-.2.6-.1.3.1 1.6.8 1.9.9.3.1.5.2.5.3.1.2.1.7-.1 1.2z"
            fill="#FFFFFF"
          />
        </svg>
      );

    case "safari":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <defs>
            <linearGradient id="vp-safari" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0%" stopColor="#38BDF8" />
              <stop offset="100%" stopColor="#2563EB" />
            </linearGradient>
          </defs>
          <rect width="24" height="24" rx="5.5" fill="url(#vp-safari)" />
          <circle cx="12" cy="12" r="8.2" stroke="#FFFFFF" strokeWidth="1.2" strokeOpacity="0.9" />
          <polygon points="12,12 16.5,7.5 13.8,13.8" fill="#EF4444" />
          <polygon points="12,12 7.5,16.5 10.2,10.2" fill="#FFFFFF" />
          <circle cx="12" cy="12" r="1.2" fill="#E2E8F0" />
        </svg>
      );

    case "youtube":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#FF0000" />
          <path d="M18.6 9.1c-.16-.62-.65-1.1-1.27-1.27C16.2 7.5 12 7.5 12 7.5s-4.2 0-5.33.33c-.62.17-1.11.65-1.27 1.27C5.08 10.24 5.08 12 5.08 12s0 1.76.32 2.9c.16.62.65 1.1 1.27 1.27 1.13.33 5.33.33 5.33.33s4.2 0 5.33-.33c.62-.17 1.11-.65 1.27-1.27.32-1.14.32-2.9.32-2.9s0-1.76-.32-2.9z" fill="#FFFFFF" fillOpacity="0.16" />
          <path d="M10.1 9.1L15.6 12l-5.5 2.9V9.1z" fill="#FFFFFF" />
        </svg>
      );

    case "spotify":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#1DB954" />
          <path d="M6.8 9.6c3.2-.9 7.6-.6 10.4.9" stroke="#111111" strokeWidth="1.8" strokeLinecap="round" />
          <path d="M7.6 12.7c2.6-.7 6.1-.4 8.5.8" stroke="#111111" strokeWidth="1.6" strokeLinecap="round" />
          <path d="M8.5 15.6c2-.5 4.7-.3 6.6.6" stroke="#111111" strokeWidth="1.4" strokeLinecap="round" />
        </svg>
      );

    case "music":
    case "apple-music":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <defs>
            <linearGradient id="vp-amusic" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0%" stopColor="#FA586A" />
              <stop offset="100%" stopColor="#D61F4B" />
            </linearGradient>
          </defs>
          <rect width="24" height="24" rx="5.5" fill="url(#vp-amusic)" />
          <path d="M16.5 6.3v8.4a2.2 2.2 0 1 1-1.4-2V9.1l-5.2 1.1v6.1a2.2 2.2 0 1 1-1.4-2V8.2l8-1.9z" fill="#FFFFFF" />
        </svg>
      );

    case "github":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#181717" />
          <path
            fillRule="evenodd"
            clipRule="evenodd"
            d="M12 4.5a7.5 7.5 0 0 0-2.37 14.61c.38.07.52-.16.52-.36v-1.28c-2.1.46-2.54-1.01-2.54-1.01-.34-.87-.84-1.1-.84-1.1-.69-.47.05-.46.05-.46.76.05 1.16.78 1.16.78.68 1.16 1.78.82 2.21.63.07-.49.26-.82.48-1.01-1.67-.19-3.44-.84-3.44-3.73 0-.82.3-1.5.78-2.03-.08-.19-.34-.96.07-2 0 0 .64-.2 2.08.77a7.2 7.2 0 0 1 3.78 0c1.44-.98 2.08-.77 2.08-.77.41 1.04.15 1.81.08 2 .48.53.77 1.2.77 2.03 0 2.9-1.77 3.54-3.46 3.73.27.24.52.7.52 1.41v2.09c0 .2.14.44.52.36A7.5 7.5 0 0 0 12 4.5z"
            fill="#FFFFFF"
          />
        </svg>
      );

    case "gpt":
    case "chatgpt":
    case "codex":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#10A37F" />
          <path
            d="M17.5 10.6a3.4 3.4 0 0 0-.3-2.8 3.5 3.5 0 0 0-3.7-1.6 3.4 3.4 0 0 0-2.6-1.2 3.5 3.5 0 0 0-3.3 2.4 3.4 3.4 0 0 0-2.3 1.7 3.5 3.5 0 0 0 .4 4.1 3.4 3.4 0 0 0 .3 2.8 3.5 3.5 0 0 0 3.7 1.6 3.4 3.4 0 0 0 2.6 1.2 3.5 3.5 0 0 0 3.3-2.4 3.4 3.4 0 0 0 2.3-1.7 3.5 3.5 0 0 0-.4-4.1zm-5.2 6.8a2.3 2.3 0 0 1-1.5-.5l.1-.1 2.4-1.4c.1-.1.2-.2.2-.3v-3.4l1 .6v2.9a2.3 2.3 0 0 1-2.2 2.2zm-4.8-2a2.3 2.3 0 0 1-.3-1.5l.1.1 2.4 1.4c.1.1.3.1.4 0l2.9-1.7v1.2l-2.5 1.4a2.3 2.3 0 0 1-3-.9zm-.6-5.2a2.3 2.3 0 0 1 1.2-1v2.9c0 .1.1.3.2.3l2.9 1.7-1 .6-2.5-1.4a2.3 2.3 0 0 1-.8-3.1zm8.4 2l-2.9-1.7 1-.6 2.5 1.4a2.3 2.3 0 0 1-.4 4.1v-2.9c0-.1-.1-.2-.2-.3zm1-1.6l-.1-.1-2.4-1.4c-.1-.1-.3-.1-.4 0l-2.9 1.7V9.8l2.5-1.4a2.3 2.3 0 0 1 3.3 2.4zm-6.4 2.1l-1-.6V9.4a2.3 2.3 0 0 1 3.8-1.7l-.1.1-2.4 1.4c-.1.1-.2.2-.2.3v3.4z"
            fill="#FFFFFF"
          />
        </svg>
      );

    case "canva":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <defs>
            <linearGradient id="vp-canva" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0%" stopColor="#00C4CC" />
              <stop offset="100%" stopColor="#7D2AE8" />
            </linearGradient>
          </defs>
          <rect width="24" height="24" rx="5.5" fill="url(#vp-canva)" />
          <path d="M15.8 14.3c-.7 1.3-2 2.2-3.6 2.2-2.5 0-4.2-1.9-4.2-4.5s1.8-4.6 4.3-4.6c1.5 0 2.7.7 3.3 1.8" stroke="#FFFFFF" strokeWidth="2.1" strokeLinecap="round" />
        </svg>
      );

    case "claude":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#D97757" />
          <path d="M12 5v14M5 12h14M7.2 7.2l9.6 9.6M16.8 7.2l-9.6 9.6" stroke="#FFFFFF" strokeWidth="1.9" strokeLinecap="round" />
        </svg>
      );

    case "gemini":
    case "antigravity":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <defs>
            <linearGradient id="vp-gem" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0%" stopColor="#4E86F5" />
              <stop offset="50%" stopColor="#9B6EF3" />
              <stop offset="100%" stopColor="#F27292" />
            </linearGradient>
          </defs>
          <rect width="24" height="24" rx="5.5" fill="#131622" />
          <path d="M12 4c.8 4.4 3.6 7.2 8 8-4.4.8-7.2 3.6-8 8-.8-4.4-3.6-7.2-8-8 4.4-.8 7.2-3.6 8-8z" fill="url(#vp-gem)" />
        </svg>
      );

    case "playwright":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#1E293B" />
          <path d="M5 7.5c2.2-.8 5.2-.6 7 .6-.2 4.1-2.1 7.3-4.6 8.2C5.2 14.9 4.5 11.4 5 7.5z" fill="#2EAD33" />
          <path d="M12 8.2c2.1-1.3 5.1-1.5 7-.6.5 3.9-.3 7.5-2.5 9-2.5-.9-4.3-4.2-4.5-8.4z" fill="#E2574C" />
        </svg>
      );

    case "obsidian":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#261C3D" />
          <polygon points="12.6,4.2 17.6,9.5 15.2,19.4 9.5,19.8 6.4,13.6 9.3,7.3" fill="#8B5CF6" />
          <polygon points="12.6,4.2 17.6,9.5 12.2,12.8 9.3,7.3" fill="#C4B5FD" />
        </svg>
      );

    case "chrome":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#FFFFFF" />
          <circle cx="12" cy="12" r="7.5" fill="#EA4335" />
          <path d="M12 12h7.5A7.5 7.5 0 0 1 12 19.5V12z" fill="#FBBC05" />
          <path d="M12 12L8.2 18.5A7.5 7.5 0 0 1 5.5 8.2L12 12z" fill="#34A853" />
          <circle cx="12" cy="12" r="3.4" fill="#FFFFFF" />
          <circle cx="12" cy="12" r="2.5" fill="#4285F4" />
        </svg>
      );

    case "context7":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#0F766E" />
          <text x="12" y="15.2" textAnchor="middle" fill="#FFFFFF" fontSize="9.5" fontWeight="700" fontFamily="-apple-system, sans-serif">
            C7
          </text>
        </svg>
      );

    case "fetch":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#0284C7" />
          <circle cx="12" cy="12" r="6.2" stroke="#FFFFFF" strokeWidth="1.5" />
          <path d="M5.8 12h12.4M12 5.8c1.9 1.8 1.9 10.6 0 12.4M12 5.8c-1.9 1.8-1.9 10.6 0 12.4" stroke="#FFFFFF" strokeWidth="1.3" />
        </svg>
      );

    case "memory":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#7C3AED" />
          <circle cx="8" cy="9" r="2" fill="#FFFFFF" />
          <circle cx="16" cy="8.5" r="2" fill="#FFFFFF" />
          <circle cx="12" cy="16" r="2.2" fill="#DDD6FE" />
          <path d="M9.6 9.8l1.7 4.4M14.7 10l-1.9 4.2M9.9 8.8l4.1-.2" stroke="#FFFFFF" strokeWidth="1.3" />
        </svg>
      );

    case "filesystem":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#3B82F6" />
          <path d="M5.5 8.5a1.5 1.5 0 0 1 1.5-1.5h3.2l1.4 1.5H17a1.5 1.5 0 0 1 1.5 1.5v6.5A1.5 1.5 0 0 1 17 18H7a1.5 1.5 0 0 1-1.5-1.5v-8z" fill="#FFFFFF" fillOpacity="0.92" />
        </svg>
      );

    case "screenpipe":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#111827" />
          <rect x="5" y="6.5" width="14" height="10" rx="2.5" stroke="#34D399" strokeWidth="1.6" />
          <circle cx="12" cy="11.5" r="2.5" fill="#34D399" />
        </svg>
      );

    case "mobilebuild":
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <rect width="24" height="24" rx="5.5" fill="#2563EB" />
          <rect x="8.2" y="5" width="7.6" height="14" rx="1.8" stroke="#FFFFFF" strokeWidth="1.6" />
          <circle cx="12" cy="16.4" r="0.9" fill="#FFFFFF" />
        </svg>
      );

    default:
      return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" className="brand-asset-svg">
          <defs>
            <linearGradient id="vp-mcp" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0%" stopColor="#6366F1" />
              <stop offset="100%" stopColor="#14B8A6" />
            </linearGradient>
          </defs>
          <rect width="24" height="24" rx="5.5" fill="url(#vp-mcp)" />
          <path d="M9.5 7v4.2M14.5 7v4.2M7.5 11.2h9v1.8a4.5 4.5 0 0 1-9 0v-1.8zM12 17.5V19" stroke="#FFFFFF" strokeWidth="1.7" strokeLinecap="round" />
        </svg>
      );
  }
}

export function BrandIcon({
  name,
  size = 20,
  preferNative = true,
  className = "",
}: {
  name: string;
  size?: number;
  preferNative?: boolean;
  className?: string;
}) {
  const key = resolveBrandKey(name);
  const canUseNative = preferNative && NATIVE_ICON_KEYS.has(key);
  const [nativeFailed, setNativeFailed] = useState(false);

  if (canUseNative && !nativeFailed) {
    return (
      <img
        src={`/app-icon/${key}.png`}
        alt=""
        width={size}
        height={size}
        loading="lazy"
        className={`brand-asset-img ${className}`}
        onError={() => setNativeFailed(true)}
      />
    );
  }

  return (
    <span className={`brand-asset-wrap ${className}`} style={{ width: size, height: size }}>
      <BrandFallbackSvg id={key} size={size} />
    </span>
  );
}
