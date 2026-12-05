"use client";

import { AnimatePresence, motion } from "motion/react";
import { useState, type ReactNode } from "react";
import { cx } from "@/lib/cx";

export function Accordion({ items }: { items: { q: string; a: ReactNode }[] }) {
	const [open, setOpen] = useState<number | null>(0);
	return (
		<ul className="divide-y divide-ink/8 border-y border-ink/8">
			{items.map((item, i) => {
				const isOpen = open === i;
				return (
					<li key={item.q}>
						<button
							type="button"
							aria-expanded={isOpen}
							onClick={() => setOpen(isOpen ? null : i)}
							className="group flex w-full cursor-pointer items-center justify-between gap-6 py-6 text-left"
						>
							<span className="text-xl font-semibold tracking-[-0.01em] transition-colors group-hover:text-accent-deep sm:text-[22px]">{item.q}</span>
							<span
								className={cx(
									"relative grid size-9 shrink-0 place-items-center rounded-full bg-panel transition-[rotate,background-color] duration-400 ease-spring group-hover:bg-panel-strong",
									isOpen && "rotate-45",
								)}
								aria-hidden="true"
							>
								<span className="absolute h-0.5 w-3.5 rounded-full bg-ink" />
								<span className="absolute h-3.5 w-0.5 rounded-full bg-ink" />
							</span>
						</button>
						<AnimatePresence initial={false}>
							{isOpen && (
								<motion.div
									initial={{ height: 0, opacity: 0 }}
									animate={{ height: "auto", opacity: 1 }}
									exit={{ height: 0, opacity: 0 }}
									transition={{ duration: 0.45, ease: [0.22, 1, 0.36, 1] }}
									className="overflow-hidden"
								>
									<motion.div
										initial={{ y: -8, filter: "blur(4px)" }}
										animate={{ y: 0, filter: "blur(0px)" }}
										transition={{ duration: 0.45, ease: [0.22, 1, 0.36, 1] }}
										className="max-w-2xl space-y-3 pb-7 text-lg leading-relaxed text-ink-soft [&_a]:font-semibold [&_a]:text-ink [&_a]:underline [&_a]:decoration-ink/25 [&_a]:underline-offset-4 [&_code]:rounded-md [&_code]:bg-panel [&_code]:px-1.5 [&_code]:py-0.5 [&_code]:text-[0.9em]"
									>
										{item.a}
									</motion.div>
								</motion.div>
							)}
						</AnimatePresence>
					</li>
				);
			})}
		</ul>
	);
}
