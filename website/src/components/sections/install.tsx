"use client";

import { motion } from "motion/react";
import { useEffect, useState } from "react";
import { site } from "@/lib/site";
import { cx } from "@/lib/cx";

/** The one-line Terminal install, sat under the hero buttons. */
export function InstallCommand({ className }: { className?: string }) {
	const [copied, setCopied] = useState(false);
	useEffect(() => {
		if (!copied) return;
		const id = window.setTimeout(() => setCopied(false), 1800);
		return () => window.clearTimeout(id);
	}, [copied]);

	const copy = () => navigator.clipboard.writeText(site.install).then(() => setCopied(true), () => {});

	return (
		<div className={cx("flex w-full max-w-[540px] flex-col items-center", className)}>
			<p className="text-[13px] font-semibold text-ink-soft/80">or paste this into Terminal</p>
			<div className="mt-2.5 flex w-full items-center gap-1 rounded-2xl bg-ink py-1 pr-1 pl-4 text-left shadow-[0_1px_0_rgb(255_255_255/0.1)_inset,0_18px_40px_-22px_rgb(31_26_21/0.6)]">
				<code className="min-w-0 flex-1 overflow-x-auto py-2.5 font-mono text-[12.5px] whitespace-nowrap text-page [mask-image:linear-gradient(90deg,#000_calc(100%-28px),transparent)] [scrollbar-width:none] sm:text-[13px]">
					<span className="text-page/40 select-none">$ </span>
					{site.install}
				</code>
				<motion.button
					type="button"
					whileTap={{ scale: 0.88 }}
					transition={{ type: "spring", stiffness: 500, damping: 28 }}
					onClick={copy}
					aria-label={copied ? "Copied" : "Copy install command"}
					title="Downloads the latest release, puts it in Applications and opens it."
					className="relative grid size-9 shrink-0 [&>*]:[grid-area:1/1] cursor-pointer place-items-center rounded-xl text-page/60 transition-colors duration-300 hover:bg-white/10 hover:text-page"
				>
					{/* Both icons stay mounted in one cell and crossfade, so nothing jumps. */}
					<CopyIcon show={!copied}>
						<rect x="8.5" y="8.5" width="12" height="12" rx="2.5" />
						<path d="M15.5 5.5v-.5a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v8.5a2 2 0 0 0 2 2h.5" />
					</CopyIcon>
					<CopyIcon show={copied}>
						<path d="M5 12.5l4.5 4.5L19 7.5" />
					</CopyIcon>
				</motion.button>
			</div>
		</div>
	);
}

function CopyIcon({ show, children }: { show: boolean; children: React.ReactNode }) {
	return (
		<motion.svg
			viewBox="0 0 24 24"
			fill="none"
			stroke="currentColor"
			strokeWidth={2}
			strokeLinecap="round"
			strokeLinejoin="round"
			aria-hidden="true"
			initial={false}
			className="size-[17px] will-change-[transform,filter,opacity]"
			// Blur + scale swap: the outgoing icon shrinks and blurs away while the incoming one
			// sharpens up from small, both in the same spot so nothing jumps.
			animate={show ? { opacity: 1, scale: 1, filter: "blur(0px)" } : { opacity: 0, scale: 0.4, filter: "blur(6px)" }}
			transition={{
				duration: 0.35,
				ease: [0.22, 1, 0.36, 1],
				// The incoming icon waits a beat so the two don't smear together.
				delay: show ? 0.06 : 0,
			}}
		>
			{children}
		</motion.svg>
	);
}
