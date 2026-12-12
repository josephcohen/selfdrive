import React, { useEffect, useRef, useState } from "react";
import { Camera, Eraser, Mic, PenTool, Square, Undo2, X } from "lucide-react";
import buildInfo from "@shared-json/build.json";
import type { FeedbackItem } from "@myapp/shared";
import type { AppRepository } from "../data/repository.ts";

export const APP_VERSION_STRING = `${buildInfo.marketingVersion} (${buildInfo.buildNumber})`;

/* -------------------------------------------------------------------------- */
/* 1. Send Feedback Sheet                                                     */
/* -------------------------------------------------------------------------- */
export function SendFeedbackModal({
  repo,
  onSubmitted,
  onClose,
}: {
  repo: AppRepository;
  onSubmitted: (item: FeedbackItem) => void;
  onClose: () => void;
}) {
  const [text, setText] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const submitNow = async () => {
    if (!text.trim() || busy) return;
    setBusy(true);
    setError(null);
    try {
      const created = await repo.submitFeedback({
        text: text.trim(),
        platform: "web",
        appVersion: APP_VERSION_STRING,
      });
      onSubmitted(created);
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not send feedback.");
    } finally {
      setBusy(false);
    }
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    await submitNow();
  };

  return (
    <div className="sheet-backdrop" onClick={onClose}>
      <div className="sheet" onClick={(e) => e.stopPropagation()} role="dialog" aria-label="Send Feedback">
        <div className="sheet-header">
          <h2 className="sheet-title">Send Feedback</h2>
          <button className="btn btn-ghost" onClick={onClose} aria-label="Close">
            <X size={18} />
          </button>
        </div>

        <form onSubmit={handleSubmit} style={{ display: "flex", flexDirection: "column", gap: 14 }}>
          <textarea
            className="text-area"
            rows={5}
            placeholder="What should MyApp do better?"
            value={text}
            onChange={(e) => setText(e.target.value)}
            onKeyDown={(e) => {
              if ((e.metaKey || e.ctrlKey) && e.key === "Enter") {
                e.preventDefault();
                void submitNow();
              }
            }}
            maxLength={5000}
            autoFocus
            required
          />
          {error && <div style={{ color: "var(--red)", fontSize: 13 }}>{error}</div>}
          <div className="sheet-footer">
            <span className="helper-text">
              ⌘↵ to send · Goes to Changelog · Web {APP_VERSION_STRING}
            </span>
            <div style={{ display: "flex", gap: 8 }}>
              <button type="button" className="btn" onClick={onClose}>Cancel</button>
              <button type="submit" className="btn btn-primary" disabled={busy || !text.trim()}>
                {busy ? "Sending…" : "Send"}
              </button>
            </div>
          </div>
        </form>
      </div>
    </div>
  );
}

/* -------------------------------------------------------------------------- */
/* 2. Record Feedback (Screen + Mic + Draggable Capsule + Fading Drawing)     */
/* -------------------------------------------------------------------------- */
interface TimedStroke {
  points: Array<{ x: number; y: number }>;
  createdAt: number;
}
interface TapRing {
  x: number;
  y: number;
  createdAt: number;
}

export function RecordFeedbackController({
  repo,
  onSubmitted,
  onCancel,
}: {
  repo: AppRepository;
  onSubmitted: (item: FeedbackItem) => void;
  onCancel: () => void;
}) {
  const [phase, setPhase] = useState<"recording" | "review">("recording");
  const [elapsed, setElapsed] = useState(0);
  const [drawing, setDrawing] = useState(false);
  const [capsulePos, setCapsulePos] = useState<{ x: number; y: number } | null>(null);
  const [recordedBlob, setRecordedBlob] = useState<Blob | null>(null);
  const [previewUrl, setPreviewUrl] = useState<string | null>(null);
  const [transcript, setTranscript] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const canvasRef = useRef<HTMLCanvasElement>(null);
  const strokesRef = useRef<TimedStroke[]>([]);
  const ringsRef = useRef<TapRing[]>([]);
  const activeStrokeRef = useRef<TimedStroke | null>(null);
  const recorderRef = useRef<MediaRecorder | null>(null);
  const chunksRef = useRef<Blob[]>([]);
  const streamsRef = useRef<MediaStream[]>([]);
  const dragOffset = useRef<{ dx: number; dy: number } | null>(null);

  useEffect(() => {
    let active = true;
    const timer = window.setInterval(() => setElapsed((s) => s + 1), 1000);

    (async () => {
      try {
        if (!navigator.mediaDevices?.getDisplayMedia) {
          return;
        }
        const display = await navigator.mediaDevices.getDisplayMedia({
          video: { width: { ideal: 1440 } },
          audio: false,
        });
        streamsRef.current.push(display);
        let combinedTracks = [...display.getVideoTracks()];
        try {
          const mic = await navigator.mediaDevices.getUserMedia({ audio: true });
          streamsRef.current.push(mic);
          combinedTracks = [...combinedTracks, ...mic.getAudioTracks()];
        } catch {
          // Proceed without mic if denied
        }
        if (!active) return;
        const stream = new MediaStream(combinedTracks);
        const mime = MediaRecorder.isTypeSupported("video/mp4")
          ? "video/mp4"
          : "video/webm";
        const recorder = new MediaRecorder(stream, { mimeType: mime });
        recorder.ondataavailable = (ev) => {
          if (ev.data.size > 0) chunksRef.current.push(ev.data);
        };
        recorder.onstop = () => {
          const blob = new Blob(chunksRef.current, { type: mime });
          setRecordedBlob(blob);
          setPreviewUrl(URL.createObjectURL(blob));
          setPhase("review");
        };
        recorder.start(250);
        recorderRef.current = recorder;
      } catch {
        // Fallback: user dismissed browser screen picker; allow reviewing text note
        if (active) setPhase("review");
      }
    })();

    return () => {
      active = false;
      window.clearInterval(timer);
      streamsRef.current.forEach((s) => s.getTracks().forEach((t) => t.stop()));
    };
  }, []);

  // Animate fading yellow strokes & tap rings while drawing is enabled
  useEffect(() => {
    if (phase !== "recording") return;
    let raf = 0;
    const render = () => {
      const canvas = canvasRef.current;
      if (canvas) {
        if (canvas.width !== window.innerWidth || canvas.height !== window.innerHeight) {
          canvas.width = window.innerWidth;
          canvas.height = window.innerHeight;
        }
        const ctx = canvas.getContext("2d");
        if (ctx) {
          ctx.clearRect(0, 0, canvas.width, canvas.height);
          const now = Date.now();
          strokesRef.current = strokesRef.current.filter((s) => now - s.createdAt < 4000);
          ringsRef.current = ringsRef.current.filter((r) => now - r.createdAt < 900);

          for (const s of strokesRef.current) {
            const alpha = Math.max(0, 1 - (now - s.createdAt) / 4000);
            if (s.points.length < 2) continue;
            ctx.save();
            ctx.globalAlpha = alpha;
            ctx.lineCap = "round";
            ctx.lineJoin = "round";
            // Dark outline + yellow stroke (matching SELF_DRIVING.md)
            ctx.strokeStyle = "rgba(0,0,0,0.85)";
            ctx.lineWidth = 8;
            ctx.beginPath();
            ctx.moveTo(s.points[0].x, s.points[0].y);
            s.points.slice(1).forEach((p) => ctx.lineTo(p.x, p.y));
            ctx.stroke();

            ctx.strokeStyle = "#FFD60A";
            ctx.lineWidth = 4;
            ctx.stroke();
            ctx.restore();
          }

          for (const r of ringsRef.current) {
            const p = (now - r.createdAt) / 900;
            ctx.save();
            ctx.globalAlpha = 1 - p;
            ctx.strokeStyle = "#FFD60A";
            ctx.lineWidth = 3;
            ctx.beginPath();
            ctx.arc(r.x, r.y, 10 + p * 28, 0, Math.PI * 2);
            ctx.stroke();
            ctx.restore();
          }
        }
      }
      raf = window.requestAnimationFrame(render);
    };
    raf = window.requestAnimationFrame(render);
    return () => window.cancelAnimationFrame(raf);
  }, [phase]);

  const stopRecording = () => {
    if (recorderRef.current && recorderRef.current.state !== "inactive") {
      recorderRef.current.stop();
    } else {
      setPhase("review");
    }
    streamsRef.current.forEach((s) => s.getTracks().forEach((t) => t.stop()));
  };

  const handleSend = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      let mediaPath: string | null = null;
      let uploadedPreview = previewUrl;
      if (recordedBlob) {
        const up = await repo.uploadFeedbackVideo(recordedBlob);
        mediaPath = up.mediaPath;
        uploadedPreview = up.previewUrl;
      }
      const created = await repo.submitFeedback({
        text: transcript.trim() || "Recorded screen feedback",
        platform: "web",
        appVersion: APP_VERSION_STRING,
        mediaPath,
        mediaPreviewUrl: uploadedPreview,
      });
      onSubmitted(created);
      onCancel();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to upload recording.");
    } finally {
      setBusy(false);
    }
  };

  const formatTime = (sec: number) =>
    `${String(Math.floor(sec / 60)).padStart(2, "0")}:${String(sec % 60).padStart(2, "0")}`;

  if (phase === "review") {
    return (
      <div className="sheet-backdrop" onClick={onCancel}>
        <div className="sheet" onClick={(e) => e.stopPropagation()} role="dialog" aria-label="Review Recorded Feedback">
          <div className="sheet-header">
            <h2 className="sheet-title">Review Feedback Recording</h2>
            <button className="btn btn-ghost" onClick={onCancel}><X size={18} /></button>
          </div>
          {previewUrl && (
            <div className="inspector-media">
              <video src={previewUrl} controls playsInline />
            </div>
          )}
          <form onSubmit={handleSend} style={{ display: "flex", flexDirection: "column", gap: 12 }}>
            <div>
              <label className="field-label">Transcript / Summary</label>
              <textarea
                className="text-area"
                rows={3}
                placeholder="Describe what you recorded or edit the transcript…"
                value={transcript}
                onChange={(e) => setTranscript(e.target.value)}
                onKeyDown={(e) => {
                  if ((e.metaKey || e.ctrlKey) && e.key === "Enter" && !busy) {
                    e.preventDefault();
                    void handleSend(e as unknown as React.FormEvent);
                  }
                }}
                required
              />
            </div>
            {error && <div style={{ color: "var(--red)", fontSize: 13 }}>{error}</div>}
            <div className="sheet-footer">
              <span className="helper-text">Goes to the Changelog, where you can follow what happens to it.</span>
              <div style={{ display: "flex", gap: 8 }}>
                <button type="button" className="btn" onClick={onCancel}>Discard</button>
                <button type="submit" className="btn btn-primary" disabled={busy}>
                  {busy ? "Uploading…" : "Send Recording"}
                </button>
              </div>
            </div>
          </form>
        </div>
      </div>
    );
  }

  return (
    <>
      {drawing && (
        <canvas
          ref={canvasRef}
          className="draw-overlay-canvas"
          onPointerDown={(e) => {
            const pt = { x: e.clientX, y: e.clientY };
            ringsRef.current.push({ ...pt, createdAt: Date.now() });
            const stroke: TimedStroke = { points: [pt], createdAt: Date.now() };
            activeStrokeRef.current = stroke;
            strokesRef.current.push(stroke);
          }}
          onPointerMove={(e) => {
            if (!activeStrokeRef.current) return;
            activeStrokeRef.current.points.push({ x: e.clientX, y: e.clientY });
          }}
          onPointerUp={() => {
            activeStrokeRef.current = null;
          }}
        />
      )}

      <div
        className="recording-capsule"
        style={
          capsulePos
            ? { left: capsulePos.x, top: capsulePos.y, transform: "none" }
            : undefined
        }
        onPointerDown={(e) => {
          if ((e.target as HTMLElement).closest("button")) return;
          const rect = (e.currentTarget as HTMLElement).getBoundingClientRect();
          dragOffset.current = { dx: e.clientX - rect.left, dy: e.clientY - rect.top };
          (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
        }}
        onPointerMove={(e) => {
          if (!dragOffset.current) return;
          setCapsulePos({
            x: Math.max(8, e.clientX - dragOffset.current.dx),
            y: Math.max(8, e.clientY - dragOffset.current.dy),
          });
        }}
        onPointerUp={() => {
          dragOffset.current = null;
        }}
      >
        <span className="rec-dot" />
        <span style={{ fontVariantNumeric: "tabular-nums", fontSize: 13, fontWeight: 600 }}>
          {formatTime(elapsed)}
        </span>
        <button
          type="button"
          className="btn"
          style={{
            background: drawing ? "#FFD60A" : "rgba(255,255,255,0.14)",
            color: drawing ? "#000" : "#fff",
            border: "none",
            padding: "4px 10px",
          }}
          onClick={() => setDrawing((d) => !d)}
        >
          <PenTool size={13} /> Draw
        </button>
        <button
          type="button"
          className="btn"
          style={{ background: "rgba(255,255,255,0.14)", color: "#fff", border: "none", padding: "4px 10px" }}
          onClick={() => {
            strokesRef.current = [];
            ringsRef.current = [];
          }}
        >
          <Eraser size={13} /> Clear
        </button>
        <button
          type="button"
          className="btn"
          style={{ background: "#FF3B30", color: "#fff", border: "none", padding: "4px 10px" }}
          onClick={stopRecording}
        >
          <Square size={12} /> Stop
        </button>
      </div>
    </>
  );
}

/* -------------------------------------------------------------------------- */
/* 3. Screenshot Feedback (Dark-Framed Mark Up + Yellow Outline + Voice Note) */
/* -------------------------------------------------------------------------- */
export function ScreenshotMarkupModal({
  repo,
  initialScreenshotDataUrl,
  onSubmitted,
  onClose,
}: {
  repo: AppRepository;
  initialScreenshotDataUrl?: string | null;
  onSubmitted: (item: FeedbackItem) => void;
  onClose: () => void;
}) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const [strokes, setStrokes] = useState<Array<Array<{ x: number; y: number }>>>([]);
  const [bgImage, setBgImage] = useState<HTMLImageElement | null>(null);
  const [caption, setCaption] = useState("");
  const [voiceActive, setVoiceActive] = useState(false);
  const [voiceNote, setVoiceNote] = useState<Blob | null>(null);
  const [busy, setBusy] = useState(false);
  const [capturingTab, setCapturingTab] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const drawingRef = useRef(false);
  const audioRecorderRef = useRef<MediaRecorder | null>(null);

  const loadImageFile = (file: File) => {
    const reader = new FileReader();
    reader.onload = () => {
      const img = new Image();
      img.onload = () => {
        setBgImage(img);
        setError(null);
      };
      img.src = String(reader.result);
    };
    reader.readAsDataURL(file);
  };

  useEffect(() => {
    if (!initialScreenshotDataUrl) return;
    const img = new Image();
    img.onload = () => setBgImage(img);
    img.src = initialScreenshotDataUrl;
  }, [initialScreenshotDataUrl]);

  // Allow pasting any screenshot (⌘V) straight onto the markup canvas
  useEffect(() => {
    const onPaste = (e: ClipboardEvent) => {
      const items = e.clipboardData?.items;
      if (!items) return;
      for (const item of Array.from(items)) {
        if (item.type.startsWith("image/")) {
          const file = item.getAsFile();
          if (file) {
            e.preventDefault();
            loadImageFile(file);
            return;
          }
        }
      }
    };
    window.addEventListener("paste", onPaste);
    return () => window.removeEventListener("paste", onPaste);
  }, []);

  const captureLiveTabFrame = async () => {
    if (!navigator.mediaDevices?.getDisplayMedia) {
      setError("Tab capture is not supported in this browser. Paste a screenshot (⌘V) or upload an image.");
      return;
    }
    setCapturingTab(true);
    setError(null);
    let stream: MediaStream | null = null;
    try {
      const constraints: DisplayMediaStreamOptions & { preferCurrentTab?: boolean } = {
        video: {
          displaySurface: "browser",
          width: { ideal: 1920 },
          height: { ideal: 1080 },
        } as MediaTrackConstraints,
        audio: false,
        preferCurrentTab: true,
      };
      stream = await navigator.mediaDevices.getDisplayMedia(constraints);
      const video = document.createElement("video");
      video.srcObject = stream;
      video.muted = true;
      video.playsInline = true;
      await new Promise<void>((resolve, reject) => {
        video.onloadedmetadata = () => resolve();
        video.onerror = () => reject(new Error("Could not read screen frame."));
      });
      await video.play();
      // Wait a frame so the video surface is painted
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      const snapCanvas = document.createElement("canvas");
      snapCanvas.width = video.videoWidth || 1280;
      snapCanvas.height = video.videoHeight || 720;
      const snapCtx = snapCanvas.getContext("2d");
      if (snapCtx) {
        snapCtx.drawImage(video, 0, 0, snapCanvas.width, snapCanvas.height);
        const dataUrl = snapCanvas.toDataURL("image/png");
        const img = new Image();
        img.onload = () => setBgImage(img);
        img.src = dataUrl;
      }
    } catch (err) {
      if (err instanceof DOMException && err.name === "NotAllowedError") {
        // user cancelled picker
      } else {
        setError(err instanceof Error ? err.message : "Could not capture tab. You can paste a screenshot (⌘V) or upload an image.");
      }
    } finally {
      stream?.getTracks().forEach((t) => t.stop());
      setCapturingTab(false);
    }
  };

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    ctx.fillStyle = "#1C1C1E";
    ctx.fillRect(0, 0, canvas.width, canvas.height);

    if (bgImage) {
      const scale = Math.min(canvas.width / bgImage.width, canvas.height / bgImage.height);
      const w = bgImage.width * scale;
      const h = bgImage.height * scale;
      ctx.drawImage(bgImage, (canvas.width - w) / 2, (canvas.height - h) / 2, w, h);
    } else {
      ctx.fillStyle = "#8E8E93";
      ctx.font = "600 18px -apple-system, sans-serif";
      ctx.textAlign = "center";
      ctx.fillText(
        "Click Capture Tab, paste a screenshot (⌘V), drop an image, or draw directly",
        canvas.width / 2,
        canvas.height / 2,
      );
    }

    for (const stroke of strokes) {
      if (stroke.length < 2) continue;
      ctx.lineCap = "round";
      ctx.lineJoin = "round";
      ctx.strokeStyle = "rgba(0,0,0,0.88)";
      ctx.lineWidth = 8;
      ctx.beginPath();
      ctx.moveTo(stroke[0].x, stroke[0].y);
      stroke.slice(1).forEach((p) => ctx.lineTo(p.x, p.y));
      ctx.stroke();

      ctx.strokeStyle = "#FFD60A";
      ctx.lineWidth = 4;
      ctx.stroke();
    }
  }, [bgImage, strokes]);

  const pointOnCanvas = (e: React.PointerEvent<HTMLCanvasElement>) => {
    const canvas = canvasRef.current!;
    const rect = canvas.getBoundingClientRect();
    return {
      x: ((e.clientX - rect.left) / rect.width) * canvas.width,
      y: ((e.clientY - rect.top) / rect.height) * canvas.height,
    };
  };

  const toggleVoiceNote = async () => {
    if (voiceActive) {
      audioRecorderRef.current?.stop();
      setVoiceActive(false);
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      const chunks: Blob[] = [];
      const rec = new MediaRecorder(stream);
      rec.ondataavailable = (ev) => chunks.push(ev.data);
      rec.onstop = () => {
        setVoiceNote(new Blob(chunks, { type: "audio/webm" }));
        stream.getTracks().forEach((t) => t.stop());
      };
      rec.start();
      audioRecorderRef.current = rec;
      setVoiceActive(true);
    } catch {
      // mic unavailable
    }
  };

  const submitScreenshot = async () => {
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      const canvas = canvasRef.current!;
      const blob = await new Promise<Blob>((resolve) =>
        canvas.toBlob((b) => resolve(b ?? new Blob()), "image/png"),
      );
      const up = await repo.uploadFeedbackVideo(blob);
      const created = await repo.submitFeedback({
        text:
          caption.trim() ||
          (voiceNote ? "Screenshot markup with voice note" : "Annotated screenshot feedback"),
        platform: "web",
        appVersion: APP_VERSION_STRING,
        mediaPath: up.mediaPath,
        mediaPreviewUrl: up.previewUrl,
      });
      onSubmitted(created);
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not send screenshot feedback.");
    } finally {
      setBusy(false);
    }
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    await submitScreenshot();
  };

  return (
    <div className="sheet-backdrop" onClick={onClose}>
      <div
        className="sheet wide"
        onClick={(e) => e.stopPropagation()}
        onDragOver={(e) => e.preventDefault()}
        onDrop={(e) => {
          e.preventDefault();
          const f = Array.from(e.dataTransfer.files).find((file) => file.type.startsWith("image/"));
          if (f) loadImageFile(f);
        }}
        role="dialog"
        aria-label="Screenshot Feedback"
      >
        <div className="sheet-header">
          <h2 className="sheet-title">Mark Up Screenshot</h2>
          <button className="btn btn-ghost" onClick={onClose}><X size={18} /></button>
        </div>

        <div className="markup-stage">
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8, flexWrap: "wrap" }}>
            <div style={{ display: "flex", gap: 8, alignItems: "center" }}>
              <button
                type="button"
                className="btn"
                style={{ fontSize: 12, padding: "5px 10px" }}
                disabled={capturingTab}
                onClick={() => void captureLiveTabFrame()}
              >
                <Camera size={13} /> {capturingTab ? "Capturing…" : "Capture Tab"}
              </button>
              <label className="btn" style={{ cursor: "pointer", fontSize: 12, padding: "5px 10px" }}>
                {bgImage ? "Replace image" : "Upload image"}
                <input
                  type="file"
                  accept="image/*"
                  style={{ display: "none" }}
                  onChange={(e) => {
                    const f = e.target.files?.[0];
                    if (f) loadImageFile(f);
                  }}
                />
              </label>
            </div>
            <div style={{ display: "flex", gap: 8 }}>
              <button
                type="button"
                className="btn"
                onClick={() => setStrokes((prev) => prev.slice(0, -1))}
                disabled={strokes.length === 0}
              >
                <Undo2 size={14} /> Undo
              </button>
              <button
                type="button"
                className={`btn ${voiceActive ? "btn-primary" : ""}`}
                onClick={toggleVoiceNote}
              >
                <Mic size={14} /> {voiceActive ? "Stop Voice" : voiceNote ? "Voice Ready" : "Voice Note"}
              </button>
            </div>
          </div>

          <canvas
            ref={canvasRef}
            width={1280}
            height={720}
            className="markup-canvas"
            onPointerDown={(e) => {
              drawingRef.current = true;
              setStrokes((prev) => [...prev, [pointOnCanvas(e)]]);
            }}
            onPointerMove={(e) => {
              if (!drawingRef.current) return;
              const pt = pointOnCanvas(e);
              setStrokes((prev) => {
                const copy = [...prev];
                copy[copy.length - 1] = [...copy[copy.length - 1], pt];
                return copy;
              });
            }}
            onPointerUp={() => {
              drawingRef.current = false;
            }}
          />
        </div>

        <form onSubmit={handleSubmit} style={{ display: "flex", flexDirection: "column", gap: 12 }}>
          <input
            className="text-input"
            placeholder="One line describing what to change…"
            value={caption}
            onChange={(e) => setCaption(e.target.value)}
            onKeyDown={(e) => {
              if ((e.metaKey || e.ctrlKey) && e.key === "Enter") {
                e.preventDefault();
                void submitScreenshot();
              }
            }}
          />
          {error && <div style={{ color: "var(--red)", fontSize: 13 }}>{error}</div>}
          <div className="sheet-footer">
            <span className="helper-text">Draw in yellow, paste (⌘V), or Capture Tab · ⌘↵ to send</span>
            <div style={{ display: "flex", gap: 8 }}>
              <button type="button" className="btn" onClick={onClose}>Cancel</button>
              <button type="submit" className="btn btn-primary" disabled={busy}>
                {busy ? "Sending…" : "Send Feedback"}
              </button>
            </div>
          </div>
        </form>
      </div>
    </div>
  );
}
