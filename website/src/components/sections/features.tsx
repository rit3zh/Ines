"use client";

import { motion } from "motion/react";
import { Reveal } from "../ui";

const tracks: { title: string; text: string; time: string; icon: () => React.JSX.Element }[] = [
	{ title: "Bars that feel the beat", text: "Level bars beside the song, moving to what's actually playing.", time: "2:41", icon: Equalizer },
	{ title: "Heart it, keep it", text: "Like a song from the player and it's in your library.", time: "1:58", icon: HeartGlyph },
	{ title: "Lyrics, on time", text: "Synced, line by line, right on the lock screen.", time: "3:12", icon: LyricsGlyph },
	{ title: "Drag & snap", text: "Move the cover or the player anywhere. It springs into place.", time: "2:05", icon: SnapGlyph },
	{ title: "Spotify & Apple Music", text: "Play in either one and Inès follows along.", time: "3:30", icon: SwapGlyph },
	{ title: "Menu bar title", text: "What's playing, tucked up beside the clock.", time: "1:44", icon: MenuBarGlyph },
	{ title: "Discord status", text: "The song and its animated cover, on your profile.", time: "2:27", icon: StatusGlyph },
	{ title: "Rests when hidden", text: "Covered by a window? It stops until you can see it again.", time: "4:03", icon: SleepGlyph },
];

export function Features() {
	return (
		<section className="w-full pt-32 lg:pt-44">
			<div className="mx-auto grid max-w-[1100px] gap-14 lg:grid-cols-[minmax(0,400px)_1fr] lg:gap-20">
				<Reveal className="lg:sticky lg:top-28 lg:self-start">
					<Sleeve />
				</Reveal>

				<ol className="border-t border-ink/10">
					{tracks.map((t, i) => (
						<motion.li
							key={t.title}
							initial={{ opacity: 0, y: 14 }}
							whileInView={{ opacity: 1, y: 0 }}
							viewport={{ once: true, margin: "0px 0px -8% 0px" }}
							transition={{ duration: 0.7, delay: i * 0.05, ease: [0.22, 1, 0.36, 1] }}
							className="group relative grid grid-cols-[2.25rem_1fr_auto] items-baseline gap-x-4 border-b border-ink/10 py-5 sm:py-6"
						>
							<span
								aria-hidden="true"
								className="absolute -inset-x-4 inset-y-1 -z-10 rounded-2xl bg-panel opacity-0 transition-opacity duration-300 group-hover:opacity-100"
							/>
							<span className="relative text-[15px] font-semibold text-ink-soft/70 tabular-nums">
								<span className="inline-block transition-[opacity,scale,filter] duration-300 ease-out-quint group-hover:scale-75 group-hover:opacity-0 group-hover:blur-[3px]">
									{String(i + 1).padStart(2, "0")}
								</span>
								<span
									aria-hidden="true"
									className="absolute top-1/2 left-0 flex -translate-y-1/2 scale-50 text-accent-deep opacity-0 blur-[3px] transition-[opacity,scale,filter] duration-500 ease-spring group-hover:scale-100 group-hover:opacity-100 group-hover:blur-none"
								>
									<t.icon />
								</span>
							</span>
							<div>
								<p className="text-[19px] leading-tight font-semibold tracking-[-0.015em] sm:text-[21px]">{t.title}</p>
								<p className="mt-1.5 text-[15px] leading-snug text-ink-soft sm:text-base">{t.text}</p>
							</div>
							<span className="text-[14px] font-medium text-ink-soft/60 tabular-nums">{t.time}</span>
						</motion.li>
					))}
				</ol>
			</div>
		</section>
	);
}

function Sleeve() {
	return (
		<div className="group relative mr-[18%] max-w-[400px]">
			<div
				aria-hidden="true"
				className="absolute inset-[3%] rounded-full shadow-[0_20px_40px_-20px_rgb(0_0_0/0.5)] transition-transform duration-[1.2s] ease-out-quint translate-x-[22%] group-hover:translate-x-[38%] group-hover:rotate-[160deg]"
				style={{
					background:
						"radial-gradient(circle, var(--color-accent) 0 15%, #2a241e 15.5% 17%, transparent 17.5%), repeating-radial-gradient(circle, #1a1612 0 1.5px, #262019 1.5px 3px), #1a1612",
				}}
			>
				<span className="absolute inset-0 rounded-full bg-[conic-gradient(from_30deg,transparent_0_20%,rgb(255_255_255/0.09)_25%,transparent_32%_70%,rgb(255_255_255/0.07)_75%,transparent_82%)]" />
				<span className="absolute top-1/2 left-1/2 size-[3%] -translate-1/2 rounded-full bg-page" />
			</div>
			<div className="relative flex aspect-square flex-col justify-between rounded-[18px] bg-ink p-7 text-page shadow-[0_40px_80px_-40px_rgb(31_26_21/0.7),inset_0_1px_0_rgb(255_255_255/0.08)] sm:p-9">
				<div className="flex items-center justify-between text-[13px] font-semibold tracking-[0.08em] text-page/50 uppercase">
					<span>Inès</span>
					<span>Side B</span>
				</div>
				<h2 className="text-[42px] leading-[0.95] font-bold tracking-[-0.035em] sm:text-[52px]">
					All the little things<span className="text-accent">.</span>
				</h2>
				<p className="text-[14px] font-medium text-page/50">{tracks.length} tracks, no skips.</p>
			</div>
		</div>
	);
}

// Each track swaps its number for its own little animated glyph on hover.
// The motion lives in globals.css (.fi-*) and only runs while the row is hovered.

function Equalizer() {
	return (
		<span className="flex h-3.5 items-end gap-[3px]">
			{[0, 0.25, 0.1].map((d, i) => (
				<span key={i} className="fi-eq h-full w-[3px] origin-bottom rounded-full bg-current [transform:scaleY(0.5)]" style={{ animationDelay: `-${d * 2}s` }} />
			))}
		</span>
	);
}

function Glyph({ children }: { children: React.ReactNode }) {
	return (
		<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" className="fi size-[22px] overflow-visible">
			{children}
		</svg>
	);
}

function HeartGlyph() {
	return (
		<Glyph>
			<path
				className="fi-heart"
				fill="currentColor"
				d="M12 20.3s-7.8-4.6-7.8-10.4A4.3 4.3 0 0 1 12 7.4a4.3 4.3 0 0 1 7.8 2.5c0 5.8-7.8 10.4-7.8 10.4Z"
			/>
		</Glyph>
	);
}

function LyricsGlyph() {
	return (
		<Glyph>
			<path className="fi-line" d="M4 7h16" />
			<path className="fi-line [animation-delay:0.35s]" d="M4 12h11" />
			<path className="fi-line [animation-delay:0.7s]" d="M4 17h14" />
		</Glyph>
	);
}

function SnapGlyph() {
	return (
		<Glyph>
			<rect x="10" y="10" width="10" height="10" rx="2.5" strokeDasharray="2.6 2.6" strokeWidth={1.6} opacity={0.55} />
			<rect className="fi-snap" x="10" y="10" width="10" height="10" rx="2.5" fill="currentColor" />
		</Glyph>
	);
}

function SwapGlyph() {
	return (
		<Glyph>
			<circle className="fi-swap-a" cx="8.5" cy="12" r="5" fill="currentColor" />
			<circle className="fi-swap-b" cx="15.5" cy="12" r="5" />
		</Glyph>
	);
}

function MenuBarGlyph() {
	return (
		<Glyph>
			<rect x="3" y="4.5" width="18" height="15" rx="3" />
			<path d="M3 9h18" />
			<path className="fi-title" d="M12 6.75h5.5" strokeWidth={1.6} />
		</Glyph>
	);
}

function StatusGlyph() {
	return (
		<Glyph>
			<circle cx="10.5" cy="8.5" r="3.5" />
			<path d="M3.5 20c.6-3.6 3.4-5.8 7-5.8 1.3 0 2.4.3 3.4.8" />
			<circle className="fi-ping" cx="18.5" cy="18" r="2.6" strokeWidth={1.4} />
			<circle cx="18.5" cy="18" r="2.6" fill="currentColor" stroke="none" />
		</Glyph>
	);
}

function SleepGlyph() {
	return (
		<Glyph>
			<path className="fi-moon" d="M19 14.6A7.5 7.5 0 1 1 9.4 5a6 6 0 0 0 9.6 9.6Z" fill="currentColor" />
			<path className="fi-z" d="M15.5 2.5h3l-3 3h3" strokeWidth={1.5} />
			<path className="fi-z [animation-delay:0.7s]" d="M20 6.5h2l-2 2h2" strokeWidth={1.3} />
		</Glyph>
	);
}
