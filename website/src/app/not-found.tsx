import type { Metadata } from "next";
import Link from "next/link";
import { BlurWords } from "@/components/ui";

export const metadata: Metadata = { title: "Not found" };

export default function NotFound() {
	return (
		<section className="relative flex w-full max-w-[760px] flex-col items-center pt-4 text-center sm:pt-10">
			<div
				aria-hidden="true"
				className="pointer-events-none absolute inset-x-0 -top-10 -z-10 mx-auto h-[420px] max-w-[720px] rounded-full opacity-70 blur-[90px]"
				style={{ background: "radial-gradient(closest-side, oklch(0.84 0.1 var(--song-hue)), transparent)" }}
			/>

			<p aria-label="404" className="flex items-center gap-[0.04em] text-[128px] leading-none font-bold tracking-[-0.06em] sm:text-[200px]">
				<span aria-hidden="true" className="animate-[nf-drop_0.9s_var(--ease-spring)_0.1s_backwards]">
					4
				</span>
				<Record />
				<span aria-hidden="true" className="animate-[nf-drop_0.9s_var(--ease-spring)_0.25s_backwards]">
					4
				</span>
			</p>

			<h1 className="mt-8 text-[40px] leading-[1.02] font-bold tracking-[-0.035em] sm:text-[56px]">
				<BlurWords text="This track skipped." delay={0.5} />
			</h1>
			<p className="mt-4 max-w-md animate-enter-lift text-lg leading-snug text-ink-soft [animation-delay:800ms]">
				The page you&rsquo;re after isn&rsquo;t on this record. Maybe it was a B-side that never got pressed.
			</p>

			<div className="mt-9 flex animate-enter-lift flex-wrap items-center justify-center gap-3 [animation-delay:950ms]">
				<Link
					href="/"
					className="group inline-flex h-14 items-center gap-2.5 rounded-full bg-ink pr-7 pl-6 text-[17px] font-semibold text-page shadow-[0_1px_0_rgb(255_255_255/0.12)_inset,0_14px_30px_-12px_rgb(31_26_21/0.55)] transition-[translate,scale,box-shadow] duration-500 ease-spring hover:-translate-y-0.5 hover:shadow-[0_1px_0_rgb(255_255_255/0.12)_inset,0_22px_40px_-14px_rgb(31_26_21/0.6)] active:translate-y-0 active:scale-[0.97] active:duration-150"
				>
					<svg viewBox="0 0 24 24" aria-hidden="true" className="size-5 transition-transform duration-500 ease-spring group-hover:-translate-x-1">
						<path fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" d="M19 12H5m6-6-6 6 6 6" />
					</svg>
					Back to side A
				</Link>
				<Link
					href="/faq"
					className="inline-flex h-14 items-center rounded-full bg-white/55 px-6 text-[17px] font-semibold text-ink shadow-[0_0_0_1px_rgb(31_26_21/0.08),0_8px_20px_-12px_rgb(31_26_21/0.25)] backdrop-blur-xl transition-[translate,background-color,box-shadow] duration-500 ease-spring hover:-translate-y-0.5 hover:bg-white/85 hover:shadow-[0_0_0_1px_rgb(31_26_21/0.1),0_16px_30px_-14px_rgb(31_26_21/0.3)] active:translate-y-0"
				>
					Read the FAQ
				</Link>
			</div>
		</section>
	);
}

/** The "0": a record that spins in, gets the needle dropped on it, and keeps skipping. */
function Record() {
	return (
		<span aria-hidden="true" className="relative mx-[0.02em] inline-block size-[0.78em] animate-[nf-spin-in_1.2s_var(--ease-out-quint)_backwards]">
			<span className="absolute inset-0 animate-[nf-skip_3.2s_ease-in-out_1.9s_infinite]">
				<span
					className="absolute inset-0 animate-[spin_2.4s_linear_infinite] rounded-full shadow-[0_24px_40px_-18px_rgb(0_0_0/0.55)]"
					style={{
						background:
							"radial-gradient(circle, oklch(0.84 0.1 var(--song-hue)) 0 17%, #2a241e 17.5% 19%, transparent 19.5%), repeating-radial-gradient(circle, #1a1612 0 1.5px, #262019 1.5px 3px), #1a1612",
					}}
				>
					<span className="absolute inset-0 rounded-full bg-[conic-gradient(from_30deg,transparent_0_20%,rgb(255_255_255/0.1)_25%,transparent_32%_70%,rgb(255_255_255/0.08)_75%,transparent_82%)]" />
					<span className="absolute top-[30%] left-1/2 size-[4%] -translate-x-1/2 rounded-full bg-ink/40" />
					<span className="absolute top-1/2 left-1/2 size-[3.5%] -translate-1/2 rounded-full bg-page" />
				</span>
			</span>
			{/* Tonearm, pivoting from the top right. */}
			<svg
				viewBox="0 0 60 100"
				className="absolute -top-[14%] -right-[30%] h-[86%] origin-[78%_10%] animate-[nf-arm_1s_var(--ease-spring)_1.2s_backwards] overflow-visible drop-shadow-[0_6px_8px_rgb(0_0_0/0.25)]"
			>
				<circle cx="47" cy="10" r="8" fill="#cbc5bc" />
				<circle cx="47" cy="10" r="3.5" fill="#8e877d" />
				<path d="M47 10 L44 62 L24 84" fill="none" stroke="#d4cec5" strokeWidth="4" strokeLinecap="round" strokeLinejoin="round" />
				<rect x="13" y="80" width="16" height="10" rx="2.5" transform="rotate(-42 21 85)" fill="#8e877d" />
			</svg>
		</span>
	);
}
