"use client";

import Image from "next/image";
import { site } from "@/lib/site";
import { DownloadButton, Reveal } from "../ui";

/** The last call: the icon, one line, one button. */
export function CallToAction() {
	return (
		<section className="w-full pt-32 pb-8 lg:pt-44">
			<Reveal className="flex flex-col items-center text-center">
				<div className="group relative animate-float">
					<div
						aria-hidden="true"
						className="pointer-events-none absolute -inset-16 -z-10 rounded-full opacity-70 blur-3xl"
						style={{ background: "radial-gradient(closest-side, oklch(0.84 0.1 var(--song-hue)), transparent)" }}
					/>
					<Image
						src="/ines-icon.png"
						alt="Inès"
						width={168}
						height={168}
						className="size-28 drop-shadow-[0_26px_30px_rgb(60_40_20/0.35)] transition-transform duration-700 ease-spring group-hover:scale-110 group-hover:rotate-[-10deg] sm:size-32"
					/>
				</div>
				<h2 className="mt-10 text-[44px] leading-[1] font-bold tracking-[-0.04em] sm:text-[64px] lg:text-[76px]">Go on, press play.</h2>
				<p className="mt-4 max-w-md text-lg text-ink-soft">It moves into your menu bar and takes it from there. A very polite houseguest.</p>
				<DownloadButton className="mt-9" />
				<p className="mt-4 text-[13px] font-medium text-ink-soft/80">{site.requirement}</p>
			</Reveal>
		</section>
	);
}
