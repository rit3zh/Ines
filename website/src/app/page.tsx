import { CallToAction } from "@/components/sections/Closing";
import { Features } from "@/components/sections/Features";
import { Hero } from "@/components/sections/Hero";
import { Lyrics } from "@/components/sections/Lyrics";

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
