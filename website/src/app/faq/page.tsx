import type { Metadata } from "next";
import { Accordion } from "@/components/Accordion";
import { site } from "@/lib/site";

export const metadata: Metadata = { title: "FAQ" };

const items = [
	{
		q: "What does Inès do?",
		a: (
			<p>
				It shows what you&rsquo;re playing around your Mac. You get animated album art and synced lyrics on the lock screen, the cover and a player on your desktop, the song in your
				menu bar, and the track on your Discord profile.
			</p>
		),
	},
	{
		q: "Which apps does it work with?",
		a: <p>Spotify and Apple Music. Play a song in either one and Inès follows along on its own.</p>,
	},
	{
		q: "Why isn't my album animated?",
		a: (
			<p>
				The animation is the album&rsquo;s own motion artwork from Apple Music, and not every album has one. When there isn&rsquo;t one, Inès shows the still cover with its colours
				instead.
			</p>
		),
	},
	{
		q: "Where do the lyrics come from?",
		a: <p>Inès asks several lyrics sources at once and keeps the best match for the song that&rsquo;s playing. Some songs don&rsquo;t have synced lyrics anywhere yet.</p>,
	},
	{
		q: "Why does it ask for permissions?",
		a: (
			<>
				<p>Automation lets it read what Spotify and Apple Music are playing, and control them from the player.</p>
				<p>Audio capture drives the level bars beside the song. Nothing is recorded or stored.</p>
			</>
		),
	},
	{
		q: "Can I move the widgets on my desktop?",
		a: <p>Yes. Drag the cover or the player anywhere and it springs to the nearest spot. If you drop one on the other, they swap places.</p>,
	},
	{
		q: "How do I show my music on Discord?",
		a: <p>Keep Discord open on your Mac and turn it on in Inès&rsquo;s settings. Your status shows the song, artist, album and animated cover.</p>,
	},
	{
		q: "Does it drain my battery?",
		a: <p>Inès only animates what you can see. When a window covers the artwork, it stops until you can see it again.</p>,
	},
	{
		q: "What do I need to run it?",
		a: <p>{site.requirement}, and Spotify or Apple Music.</p>,
	},
	{
		q: "Can I build it myself?",
		a: (
			<p>
				Yes. Open <code>Inès.xcodeproj</code> in Xcode 27.2 or later and run the <code>Inès</code> scheme. The source is <a href={site.repo}>on GitHub</a>.
			</p>
		),
	},
	{
		q: "How is it related to Canapé?",
		a: (
			<p>
				Inès is heavily inspired by <a href="https://trycanape.com">Canapé</a>. It&rsquo;s one long-time Canapé user&rsquo;s own take on making the music you&rsquo;re playing
				part of your Mac. If you like Inès, go and look at Canapé too.
			</p>
		),
	},
];

export default function FAQ() {
	return (
		<div className="w-full max-w-3xl">
			<h1 className="animate-enter-lift text-6xl font-bold tracking-[-0.03em] sm:text-7xl">FAQ</h1>
			<p className="mt-4 animate-enter-lift text-lg text-ink-soft [animation-delay:450ms]">The things people ask most.</p>
			<div className="mt-14 animate-enter-lift [animation-delay:600ms]">
				<Accordion items={items} />
			</div>
			<p className="mt-14 text-lg text-ink-soft">
				Something else?{" "}
				<a href={`${site.repo}/issues`} className="font-semibold text-ink underline decoration-ink/25 underline-offset-4 hover:decoration-ink">
					Open an issue on GitHub
				</a>
				.
			</p>
		</div>
	);
}
