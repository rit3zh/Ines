"use client";

import { motion } from "motion/react";
import { useEffect, useRef, useState } from "react";
import { useInView } from "@/lib/hooks";
import { LyricsIcon } from "../Icons";
import { Eyebrow, Reveal } from "../ui";

/** Lyrics on the lock screen, as recorded on a MacBook. */
export function Lyrics() {
	const [ref, inView] = useInView<HTMLDivElement>("0px");
	const video = useRef<HTMLVideoElement>(null);
	useEffect(() => {
		if (inView) video.current?.play().catch(() => {});
		else video.current?.pause();
	}, [inView]);

	return (
		<section className="w-full pt-32 lg:pt-44">
			<div className="mx-auto w-full max-w-[1100px]">
				<Reveal className="flex flex-col items-start md:items-center md:text-center">
					<Eyebrow>
						<LyricsIcon className="size-3.5 [--icon-cut:var(--color-panel)]" />
						Lyrics
					</Eyebrow>
					<h2 className="mt-5 text-[44px] leading-[1.02] font-bold tracking-[-0.025em] md:text-[56px] lg:text-[68px]">
						<SungWords words={["Sing", "along,"]} active={inView} /> badly.
					</h2>
					<p className="mt-5 max-w-xl text-xl leading-snug text-ink-soft">
						Tap the lyrics button on the lock screen. The cover slides over and each line lights up right on time. Your neighbours have been warned.
					</p>
				</Reveal>

				<Reveal delay={0.1}>
					<div
						ref={ref}
						className="group relative mt-14 aspect-[1920/1248] overflow-hidden rounded-[22px] bg-stage shadow-[0_60px_120px_-50px_rgb(60_40_20/0.5),0_0_0_1px_rgb(31_26_21/0.06)] ring-[10px] ring-white/50 sm:rounded-[32px]"
					>
						<video
							ref={video}
							src="/media/lyrics/lyrics-view.mp4"
							poster="/media/lyrics/lyrics-view.jpg"
							muted
							loop
							playsInline
							preload="metadata"
							className="absolute inset-0 size-full object-cover transition-[scale] duration-[1.4s] ease-out-quint group-hover:scale-[1.025]"
						/>
						<div className="absolute bottom-4 left-4 flex items-center gap-2.5 rounded-full bg-black/25 py-1.5 pr-4 pl-1.5 text-[13px] font-medium text-white/90 backdrop-blur-xl transition-[translate,opacity] duration-500 ease-out-quint sm:bottom-6 sm:left-6 sm:translate-y-2 sm:opacity-0 sm:group-hover:translate-y-0 sm:group-hover:opacity-100">
							{/* eslint-disable-next-line @next/next/no-img-element */}
							<img src="/media/covers/once-in-a-long-long-while.jpg" alt="" className="size-6 rounded-full object-cover" />
							St. Eriksplan · Low Roar
						</div>
					</div>
				</Reveal>
			</div>
		</section>
	);
}

/** Words filling in one after another, as they're sung, again every few seconds. */
function SungWords({ words, active }: { words: string[]; active: boolean }) {
	const [run, setRun] = useState(0);
	useEffect(() => {
		if (!active) return;
		const id = window.setInterval(() => setRun((r) => r + 1), 4800);
		return () => window.clearInterval(id);
	}, [active]);

	const per = 0.55;
	return (
		<span key={run}>
			{words.map((w, i) => (
				<span key={i}>
					<motion.span
						className="sung"
						initial={{ backgroundPosition: "100% 0%" }}
						animate={active ? { backgroundPosition: "0% 0%" } : { backgroundPosition: "100% 0%" }}
						transition={{ duration: per, delay: 0.3 + i * per, ease: "linear" }}
					>
						{w}
					</motion.span>
					{i < words.length - 1 ? " " : ""}
				</span>
			))}
		</span>
	);
}
