"use client";

import { AnimatePresence, motion } from "motion/react";
import Image from "next/image";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";
import { site } from "@/lib/site";
import { GitHubIcon } from "./icons";
import { DownloadButton, NavLink } from "./ui";
import { cx } from "@/lib/cx";

const MotionLink = motion.create(Link);
const spring = { type: "spring", stiffness: 380, damping: 22, mass: 0.8 } as const;

export function SiteHeader() {
	const [scrolled, setScrolled] = useState(false);
	const pathname = usePathname();
	// Each click on the logo swaps the flower for the next colour: the old one blurs away
	// as the new one blurs and scales in over it.
	const [turn, setTurn] = useState(0);
	useEffect(() => {
		const on = () => setScrolled(window.scrollY > 12);
		on();
		window.addEventListener("scroll", on, { passive: true });
		return () => window.removeEventListener("scroll", on);
	}, []);

	return (
		<header
			className={cx(
				"fixed inset-x-0 top-0 z-40 border-b transition-[background-color,border-color,backdrop-filter] duration-500 ease-out-quint",
				scrolled ? "border-ink/[0.07] bg-page/75 backdrop-blur-md backdrop-saturate-150" : "border-transparent bg-transparent",
			)}
		>
			<div className="mx-auto flex h-16 w-full max-w-[calc(1260px+12.5vw)] items-center justify-between px-[6.25vw]">
				<MotionLink
					href="/"
					onClick={(e: React.MouseEvent) => {
						setTurn((t) => t + 1);
						// Already home: glide back to the top instead of re-navigating.
						if (pathname === "/") {
							e.preventDefault();
							window.scrollTo({ top: 0, behavior: "smooth" });
						}
					}}
					initial="rest"
					whileHover="hover"
					whileTap="tap"
					className="flex animate-header-rise items-center gap-2.5"
				>
					<motion.span
						className="grid size-9 will-change-transform"
						variants={{ rest: { rotate: 0, scale: 1 }, hover: { rotate: -14, scale: 1.1 }, tap: { rotate: -6, scale: 0.92 } }}
						transition={spring}
					>
						<AnimatePresence initial={false}>
							<motion.span
								key={turn}
								className="block size-full [grid-area:1/1]"
								initial={{ opacity: 0, scale: 0.55, filter: `hue-rotate(${turn * 72}deg) blur(8px)` }}
								animate={{ opacity: 1, scale: 1, filter: `hue-rotate(${turn * 72}deg) blur(0px)` }}
								exit={{ opacity: 0, scale: 1.25, filter: `hue-rotate(${turn * 72}deg) blur(8px)` }}
								transition={{
									scale: { type: "spring", stiffness: 260, damping: 20, mass: 0.9 },
									default: { duration: 0.45, ease: [0.22, 1, 0.36, 1] },
								}}
							>
								<Image
									src="/ines-icon.png"
									alt=""
									width={40}
									height={40}
									priority
									className="size-full drop-shadow-[0_4px_10px_rgb(0_0_0/0.18)]"
								/>
							</motion.span>
						</AnimatePresence>
					</motion.span>
					<span className="text-[22px] font-bold tracking-[-0.02em]">Inès</span>
				</MotionLink>
				<nav className="flex animate-enter-lift items-center gap-1 [animation-delay:150ms]">
					<span className="max-sm:hidden">
						<NavLink href="/faq">FAQ</NavLink>
					</span>
					<a
						href={site.repo}
						aria-label="Inès on GitHub"
						className="group relative grid size-10 place-items-center rounded-full text-ink/70 transition-colors duration-300 hover:text-ink"
					>
						<span className="absolute inset-0 -z-10 scale-75 rounded-full bg-ink/[0.06] opacity-0 blur-sm transition-[scale,opacity,filter] duration-400 ease-spring group-hover:scale-100 group-hover:opacity-100 group-hover:blur-none" />
						<GitHubIcon className="size-5" />
					</a>
					<DownloadButton size="sm" className="ml-1.5" />
				</nav>
			</div>
		</header>
	);
}
