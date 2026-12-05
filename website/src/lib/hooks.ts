"use client";

import { useEffect, useRef, useState } from "react";

/** Whether the element is on screen (with some margin). */
export function useInView<T extends Element>(margin = "0px", initial = false) {
	const ref = useRef<T>(null);
	const [inView, setInView] = useState(initial);
	useEffect(() => {
		const el = ref.current;
		if (!el) return;
		const io = new IntersectionObserver(([entry]) => setInView(entry.isIntersecting), { rootMargin: margin });
		io.observe(el);
		return () => io.disconnect();
	}, [margin]);
	return [ref, inView] as const;
}

/** Tints the page with a song's hue (`--song-hue` is animatable, see globals.css). */
export function useSongHue(hue: number, active = true) {
	useEffect(() => {
		if (active) document.documentElement.style.setProperty("--song-hue", String(hue));
	}, [hue, active]);
}
