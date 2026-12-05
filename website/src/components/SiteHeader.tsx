"use client";

import Image from "next/image";
import Link from "next/link";
import { useEffect, useState } from "react";
import { site } from "@/lib/site";
import { GitHubIcon } from "./Icons";
import { DownloadButton, NavLink } from "./ui";
import { cx } from "@/lib/cx";

export function SiteHeader() {
	const [scrolled, setScrolled] = useState(false);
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
			{/* Pinned to the top edge; once the page moves under it, a light frost and a hairline. */}
			<div className="mx-auto flex h-16 w-full max-w-[calc(1260px+12.5vw)] items-center justify-between px-[6.25vw]">
				<Link href="/" className="group flex animate-header-rise items-center gap-2.5">
					<Image
						src="/ines-icon.png"
						alt=""
						width={40}
						height={40}
						priority
						className="size-9 drop-shadow-[0_4px_10px_rgb(0_0_0/0.18)] transition-transform duration-700 ease-spring group-hover:rotate-[-14deg] group-hover:scale-110"
					/>
					<span className="text-[22px] font-bold tracking-[-0.02em]">Inès</span>
				</Link>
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
