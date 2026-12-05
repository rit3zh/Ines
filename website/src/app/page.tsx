import { CallToAction } from "@/components/sections/closing";
import { Features } from "@/components/sections/features";
import { Hero } from "@/components/sections/hero";
import { Lyrics } from "@/components/sections/lyrics";

export default function Home() {
	return (
		<div className="flex w-full max-w-[1260px] flex-col items-center">
			<Hero />
			<Lyrics />
			<Features />
			<CallToAction />
		</div>
	);
}
