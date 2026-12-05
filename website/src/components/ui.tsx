"use client";

import { motion, type HTMLMotionProps } from "motion/react";
import Link from "next/link";
import type { ReactNode } from "react";
import { site } from "@/lib/site";
import { AppleIcon, GitHubIcon } from "./Icons";
import { cx } from "@/lib/cx";

/** Comes into focus as it scrolls into view: fades, lifts, unblurs. */
export function Reveal({ children, delay = 0, className, y = 28, ...rest }: { children: ReactNode; delay?: number; y?: number } & HTMLMotionProps<"div">) {
	return (
		<motion.div
			className={className}
			initial={{ opacity: 0, y, filter: "blur(10px)" }}
			whileInView={{ opacity: 1, y: 0, filter: "blur(0px)" }}
			viewport={{ once: true, margin: "0px 0px -12% 0px" }}
			transition={{ duration: 0.9, delay, ease: [0.22, 1, 0.36, 1] }}
			{...rest}
		>
			{children}
		</motion.div>
	);
}

/** Words that blur into focus one after another. */
export function BlurWords({ text, className, delay = 0, stagger = 0.06 }: { text: string; className?: string; delay?: number; stagger?: number }) {
	const words = text.split(" ");
	return (
		<span className={className}>
			{words.map((w, i) => (
				<span key={i}>
					<motion.span
						className="inline-block"
						initial={{ opacity: 0, y: "0.35em", filter: "blur(12px)" }}
						animate={{ opacity: 1, y: "0em", filter: "blur(0px)" }}
						transition={{ duration: 0.9, delay: delay + i * stagger, ease: [0.22, 1, 0.36, 1] }}
					>
						{w}
					</motion.span>
					{/* The space sits outside the inline-block, so it isn't swallowed. */}
					{i < words.length - 1 ? " " : null}
				</span>
			))}
		</span>
	);
}

export function DownloadButton({ size = "lg", className, light }: { size?: "sm" | "lg"; className?: string; light?: boolean }) {
	return (
		<a
			href={site.download}
			className={cx(
				"group relative isolate inline-flex items-center justify-center gap-2 overflow-hidden rounded-full font-semibold whitespace-nowrap",
				"transition-[translate,scale,box-shadow] duration-500 ease-spring hover:-translate-y-0.5 active:translate-y-0 active:scale-[0.97] active:duration-150",
				light
					? "bg-white text-ink shadow-[0_10px_30px_-10px_rgb(0_0_0/0.5)] hover:shadow-[0_18px_40px_-12px_rgb(255_255_255/0.35)]"
					: "bg-ink text-page shadow-[0_1px_0_rgb(255_255_255/0.12)_inset,0_14px_30px_-12px_rgb(31_26_21/0.55)] hover:shadow-[0_1px_0_rgb(255_255_255/0.12)_inset,0_22px_40px_-14px_rgb(31_26_21/0.6)]",
				size === "lg" ? "h-14 pr-7 pl-6 text-[17px]" : "h-10 pr-4.5 pl-4 text-[15px]",
				className,
			)}
		>
			{/* A sheen that sweeps across on hover. */}
			<span
				aria-hidden="true"
				className={cx(
					"pointer-events-none absolute inset-y-0 left-0 -z-10 w-1/2 -translate-x-[120%] blur-md group-hover:animate-shine",
					light ? "bg-gradient-to-r from-transparent via-black/8 to-transparent" : "bg-gradient-to-r from-transparent via-white/25 to-transparent",
				)}
			/>
			<AppleIcon className={cx("-mt-0.5 transition-transform duration-500 ease-spring group-hover:-rotate-8 group-hover:scale-110", size === "lg" ? "size-5" : "size-4")} />
			<span>{size === "lg" ? "Download for Mac" : "Download"}</span>
		</a>
	);
}

export function GitHubButton({ className, compact }: { className?: string; compact?: boolean }) {
	return (
		<a
			href={site.repo}
			className={cx(
				"group inline-flex items-center justify-center gap-2 rounded-full font-semibold whitespace-nowrap text-ink",
				"bg-white/55 shadow-[0_0_0_1px_rgb(31_26_21/0.08),0_8px_20px_-12px_rgb(31_26_21/0.25)] backdrop-blur-xl",
				"transition-[translate,background-color,box-shadow] duration-500 ease-spring hover:-translate-y-0.5 hover:bg-white/85 hover:shadow-[0_0_0_1px_rgb(31_26_21/0.1),0_16px_30px_-14px_rgb(31_26_21/0.3)] active:translate-y-0",
				compact ? "h-10 px-4 text-[15px]" : "h-14 px-6 text-[17px]",
				className,
			)}
		>
			<GitHubIcon className={cx("transition-transform duration-500 ease-spring group-hover:rotate-[360deg]", compact ? "size-4" : "size-5")} />
			<span>{compact ? "GitHub" : "View on GitHub"}</span>
		</a>
	);
}

/** A nav link: a soft frosted pill blurs in behind it on hover. */
export function NavLink({ href, children }: { href: string; children: ReactNode }) {
	return (
		<Link href={href} className="group relative rounded-full px-4 py-2 text-[15px] font-semibold text-ink/70 transition-colors duration-300 hover:text-ink">
			<span
				aria-hidden="true"
				className="absolute inset-0 -z-10 scale-75 rounded-full bg-ink/[0.06] opacity-0 blur-sm transition-[scale,opacity,filter] duration-400 ease-spring group-hover:scale-100 group-hover:opacity-100 group-hover:blur-none"
			/>
			{children}
		</Link>
	);
}

export function Eyebrow({ children, className }: { children: ReactNode; className?: string }) {
	return (
		<p className={cx("inline-flex items-center gap-2 rounded-full bg-panel px-3.5 py-1.5 text-[13px] font-semibold tracking-[0.02em] text-accent-deep uppercase", className)}>
			{children}
		</p>
	);
}

export function SectionTitle({ children, className }: { children: ReactNode; className?: string }) {
	return (
		<h2 className={cx("mt-5 text-[44px] leading-[1.02] font-bold tracking-[-0.025em] md:text-[56px] lg:text-[68px]", className)}>
			{children}
		</h2>
	);
}
