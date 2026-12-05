"use client";

import { AnimatePresence, motion } from "motion/react";
import { useEffect, useRef, useState } from "react";
import { cx } from "@/lib/cx";
import { useInView, useSongHue } from "@/lib/hooks";
import { site } from "@/lib/site";
import { songs } from "@/lib/songs";
import { appleBody, appleLeaf } from "../Icons";
import { BlurWords, DownloadButton, GitHubButton } from "../ui";

/** How long each recording has the stage. */
const STEP = 7000;
const ease = [0.22, 1, 0.36, 1] as const;

export function Hero() {
	const [step, setStep] = useState(0);
	const [stage, inView] = useInView<HTMLDivElement>("0px", true);
	const song = songs[step];
	useSongHue(song.hue, inView);

	useEffect(() => {
		if (!inView) return;
		const id = window.setTimeout(() => setStep((s) => (s + 1) % songs.length), STEP);
		return () => window.clearTimeout(id);
	}, [step, inView]);

	return (
		<section className="flex w-full flex-col items-center text-center">
			<h1 className="text-[3.1rem] leading-[1.02] font-bold tracking-[-0.04em] sm:text-7xl lg:text-[6.5rem]">
				<BlurWords text="Your" delay={0.15} /> <AppleMac delay={0.25} /> <BlurWords text="has" delay={0.4} />
				<br className="max-sm:hidden" /> <Marker delay={1.05}>
					<BlurWords text="great taste" delay={0.5} />
				</Marker> <BlurWords text="in music." delay={0.65} />
			</h1>
			<p className="mt-7 max-w-[30rem] animate-enter-lift text-lg leading-snug text-ink-soft [animation-delay:800ms] sm:text-xl">
				Your lock screen, desktop and menu bar, dressed up in whatever you&rsquo;re playing.
			</p>
			<div className="mt-9 flex animate-enter-lift flex-wrap items-center justify-center gap-3 [animation-delay:950ms]">
				<DownloadButton />
				<GitHubButton />
			</div>
			<p className="mt-4 animate-enter-lift text-[13px] font-medium text-ink-soft/80 [animation-delay:1050ms]">{site.requirement}</p>

			<div ref={stage} className="relative mt-20 flex w-full max-w-[1196px] animate-enter-lift flex-col items-center [animation-delay:1200ms] sm:mt-24 lg:px-8">
				{/* A soft glow in the song's colour, breathing behind the laptop. */}
				<div
					aria-hidden="true"
					className="pointer-events-none absolute inset-x-[4%] top-[6%] bottom-[22%] -z-10 rounded-full opacity-80 blur-[80px] sm:blur-[110px]"
					style={{ background: "radial-gradient(closest-side, oklch(0.8 0.12 var(--song-hue)), oklch(0.88 0.07 calc(var(--song-hue) + 40) / 0.6) 60%, transparent)" }}
				/>

				<MacBook>
					<LockPane index={step} running={inView} />
				</MacBook>

				<div className="mt-12 flex flex-wrap items-center justify-center gap-2">
					{songs.map((s, i) => (
						<SongChip key={s.id} active={i === step} running={inView} cover={s.cover} title={s.title} onPick={() => setStep(i)} />
					))}
				</div>
				<div className="mt-5 grid min-h-[3.4em] max-w-[30rem] text-[17px] leading-snug text-ink-soft">
					<AnimatePresence initial={false}>
						<motion.p
							key={song.id}
							className="[grid-area:1/1]"
							initial={{ opacity: 0, y: 8, filter: "blur(6px)" }}
							animate={{ opacity: 1, y: 0, filter: "blur(0px)" }}
							exit={{ opacity: 0, y: -8, filter: "blur(6px)" }}
							transition={{ duration: 0.6, ease }}
						>
							<strong className="font-semibold text-ink">{song.artist}.</strong> {song.note}
						</motion.p>
					</AnimatePresence>
				</div>
				<p className="mt-2 text-[13px] font-medium text-ink-soft/70">Recorded on a MacBook. No edits.</p>
			</div>
		</section>
	);
}

/**
 * "Mac", with the Apple logo before it. On mount the apple springs up out of
 * a blur, then its leaf drops onto the stem and settles with a wobble.
 */
function AppleMac({ delay = 0 }: { delay?: number }) {
	return (
		<span className="inline-flex items-baseline whitespace-nowrap">
			<motion.svg
				viewBox="0 0 24 24"
				aria-hidden="true"
				className="mr-[0.06em] inline-block size-[0.82em] self-center overflow-visible"
				style={{ translateY: "-0.06em" }}
				initial={{ opacity: 0, scale: 0.3, rotate: -28, y: "0.4em", filter: "blur(10px)" }}
				animate={{ opacity: 1, scale: 1, rotate: 0, y: "0em", filter: "blur(0px)" }}
				transition={{
					default: { type: "spring", bounce: 0.45, duration: 1.1, delay },
					opacity: { duration: 0.4, delay },
					filter: { duration: 0.6, delay },
				}}
			>
				<motion.path
					fill="currentColor"
					d={appleLeaf}
					style={{ transformBox: "fill-box", transformOrigin: "0% 100%" }}
					initial={{ opacity: 0, rotate: -75, scale: 0.2 }}
					animate={{ opacity: 1, rotate: 0, scale: 1 }}
					transition={{
						default: { type: "spring", bounce: 0.6, duration: 1.2, delay: delay + 0.55 },
						opacity: { duration: 0.2, delay: delay + 0.55 },
					}}
				/>
				<path fill="currentColor" d={appleBody} />
			</motion.svg>
			<BlurWords text="Mac" delay={delay + 0.1} />
		</span>
	);
}

/** A MacBook: the display in its bezel, with the notch, sitting on the lip of the base. */
function MacBook({ children }: { children: React.ReactNode }) {
	return (
		<div className="flex w-full flex-col items-center">
			<div className="relative w-full rounded-[16px] bg-[#0a0a0b] p-[5px] pb-[8px] shadow-[0_0_0_1px_rgb(31_26_21/0.14),inset_0_0_0_1px_rgb(255_255_255/0.08)] sm:rounded-[26px] sm:p-[9px] sm:pb-[14px]">
				<div className="@container relative aspect-[1470/956] w-full overflow-hidden rounded-t-[11px] rounded-b-[3px] bg-stage sm:rounded-t-[18px] sm:rounded-b-[4px]">
					{children}
					<span aria-hidden="true" className="absolute top-0 left-1/2 z-10 h-[3.35%] w-[12.18%] -translate-x-1/2 rounded-b-[0.75cqw] bg-[#0a0a0b]" />
					{/* The glass: a faint sheen across the top corner. */}
					<span aria-hidden="true" className="pointer-events-none absolute inset-0 z-10 bg-[linear-gradient(115deg,rgb(255_255_255/0.07)_0%,transparent_28%)]" />
				</div>
			</div>
			<div
				aria-hidden="true"
				className="relative h-[9px] w-[110%] rounded-t-[2px] rounded-b-[40%_100%] bg-[linear-gradient(180deg,#e9e5df_0%,#cbc5bc_45%,#8e877d_100%)] shadow-[0_30px_50px_-18px_rgb(60_40_20/0.55),0_60px_100px_-40px_rgb(60_40_20/0.45)] sm:h-[16px]"
			>
				<span className="absolute top-0 left-1/2 h-[45%] w-[13%] -translate-x-1/2 rounded-b-[10px] bg-[linear-gradient(180deg,#b8b1a6,#d4cec5)]" />
			</div>
		</div>
	);
}

/** A song to jump to: its cover spins like a record while it plays, and the pill fills up as the take runs. */
function SongChip({ active, running, cover, title, onPick }: { active: boolean; running: boolean; cover: string; title: string; onPick: () => void }) {
	return (
		<button
			type="button"
			aria-pressed={active}
			onClick={onPick}
			className={cx(
				"group relative isolate flex h-11 cursor-pointer items-center gap-2.5 overflow-hidden rounded-full py-1.5 pr-4.5 pl-1.5 text-[15px] font-semibold tracking-[-0.01em] transition-colors duration-300",
				active ? "text-page" : "text-ink/65 hover:text-ink",
			)}
		>
			{active ? (
				<motion.span layoutId="song-chip" className="absolute inset-0 -z-10 overflow-hidden rounded-full bg-ink" transition={{ type: "spring", bounce: 0.2, duration: 0.55 }}>
					<span
						className="absolute inset-0 origin-left animate-[grow_var(--step)_linear_forwards] bg-white/12"
						style={{ ["--step" as string]: `${STEP}ms`, animationPlayState: running ? "running" : "paused" }}
					/>
				</motion.span>
			) : (
				<span className="absolute inset-0 -z-10 rounded-full bg-panel transition-colors duration-300 group-hover:bg-panel-strong" />
			)}
			{/* eslint-disable-next-line @next/next/no-img-element */}
			<img
				src={cover}
				alt=""
				className={cx(
					"size-8 rounded-full object-cover shadow-[0_0_0_1px_rgb(0_0_0/0.08)] transition-transform duration-500 ease-spring group-hover:scale-105",
					active && "animate-[spin_9s_linear_infinite]",
				)}
			/>
			{title}
		</button>
	);
}

/** A highlighter swipe through the lower half of the words, drawn once they've landed. */
function Marker({ children, delay = 0 }: { children: React.ReactNode; delay?: number }) {
	return (
		<span className="relative isolate inline-block whitespace-nowrap">
			<motion.span
				aria-hidden="true"
				className="absolute inset-x-[-0.06em] bottom-[0.04em] -z-10 h-[0.44em] origin-left rounded-[0.06em] bg-accent"
				initial={{ scaleX: 0, rotate: -1.2 }}
				animate={{ scaleX: 1, rotate: -1.2 }}
				transition={{ delay, duration: 0.75, ease: [0.65, 0, 0.35, 1] }}
			/>
			{children}
		</span>
	);
}

/** Inès's lock screen, as recorded. The takes are short, so each loops while it has the stage. */
function LockPane({ index, running }: { index: number; running: boolean }) {
	const song = songs[index];
	const video = useRef<HTMLVideoElement>(null);
	useEffect(() => {
		if (running) video.current?.play().catch(() => {});
		else video.current?.pause();
	}, [running, index]);

	return (
		<AnimatePresence initial={false}>
			<motion.video
				key={song.id}
				ref={video}
				className="absolute inset-0 size-full object-cover"
				src={song.video}
				poster={song.poster}
				muted
				loop
				playsInline
				autoPlay
				preload="auto"
				initial={{ opacity: 0, scale: 1.03, filter: "blur(12px)" }}
				animate={{ opacity: 1, scale: 1, filter: "blur(0px)" }}
				exit={{ opacity: 0 }}
				transition={{ duration: 0.9, ease: "easeInOut" }}
			/>
		</AnimatePresence>
	);
}
