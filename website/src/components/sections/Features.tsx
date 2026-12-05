"use client";

import { motion } from "motion/react";
import { Reveal } from "../ui";

/** Everything else Inès does, laid out as the B-side of a record. */
const tracks: { title: string; text: string; time: string }[] = [
	{ title: "Bars that feel the beat", text: "Level bars beside the song, moving to what's actually playing.", time: "2:41" },
	{ title: "Heart it, keep it", text: "Like a song from the player and it's in your library.", time: "1:58" },
	{ title: "Lyrics, on time", text: "Synced, line by line, right on the lock screen.", time: "3:12" },
	{ title: "Drag & snap", text: "Move the cover or the player anywhere. It springs into place.", time: "2:05" },
	{ title: "Spotify & Apple Music", text: "Play in either one and Inès follows along.", time: "3:30" },
	{ title: "Menu bar title", text: "What's playing, tucked up beside the clock.", time: "1:44" },
	{ title: "Discord status", text: "The song and its animated cover, on your profile.", time: "2:27" },
	{ title: "Rests when hidden", text: "Covered by a window? It stops until you can see it again.", time: "4:03" },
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
							{/* The row lights up under the pointer, the way a tracklist does. */}
							<span
								aria-hidden="true"
								className="absolute -inset-x-4 inset-y-1 -z-10 rounded-2xl bg-panel opacity-0 transition-opacity duration-300 group-hover:opacity-100"
							/>
							<span className="relative text-[15px] font-semibold text-ink-soft/70 tabular-nums">
								<span className="transition-opacity duration-200 group-hover:opacity-0">{String(i + 1).padStart(2, "0")}</span>
								<Equalizer />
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

/** The record: a dark sleeve with the title on it, the disc peeking out and sliding further on hover. */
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

/** "Now playing": three bars bobbing in place of the track number. */
function Equalizer() {
	return (
		<span aria-hidden="true" className="absolute top-1/2 left-0 flex h-3.5 -translate-y-1/2 items-end gap-[3px] opacity-0 transition-opacity duration-200 group-hover:opacity-100">
			{[0, 0.25, 0.1].map((d, i) => (
				<span key={i} className="h-full w-[3px] origin-bottom animate-[eq_0.9s_ease-in-out_infinite] rounded-full bg-accent-deep" style={{ animationDelay: `-${d * 2}s` }} />
			))}
		</span>
	);
}
