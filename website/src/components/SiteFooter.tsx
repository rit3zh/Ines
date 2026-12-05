import Link from "next/link";
import { site } from "@/lib/site";
import { GitHubIcon } from "./Icons";

export function SiteFooter() {
	return (
		<footer className="overflow-hidden px-6 pt-16">
			<div className="mx-auto flex max-w-[1100px] flex-col items-center gap-5 text-center">
				<div className="flex items-center gap-2">
					<Link href="/faq" className="rounded-full bg-panel px-4 py-2 text-[14px] font-semibold text-ink/70 transition-[background-color,color,translate] duration-300 ease-spring hover:-translate-y-0.5 hover:bg-panel-strong hover:text-ink">
						FAQ
					</Link>
					<a
						href={site.repo}
						aria-label="Inès on GitHub"
						className="grid size-9 place-items-center rounded-full bg-panel text-ink/70 transition-[background-color,color,translate] duration-300 ease-spring hover:-translate-y-0.5 hover:bg-panel-strong hover:text-ink"
					>
						<GitHubIcon className="size-4" />
					</a>
				</div>
				<p className="text-[13px] text-ink-soft/80">
					Made on a Mac, with love for{" "}
					<a href="https://trycanape.com" className="font-semibold text-ink/70 underline decoration-ink/20 underline-offset-4 transition-colors hover:text-ink hover:decoration-ink">
						Canapé
					</a>
					.
				</p>
			</div>
			{/* The name, huge and faint, sinking into the page. */}
			<p
				aria-hidden="true"
				className="mx-auto -mb-[0.22em] mt-6 max-w-[1100px] bg-gradient-to-b from-panel-strong to-page bg-clip-text text-center text-[29vw] leading-[0.9] font-bold tracking-[-0.06em] text-transparent select-none xl:text-[330px]"
			>
				Inès
			</p>
		</footer>
	);
}
