/** The lock screen recordings the hero plays, one per song. */
export type Song = {
	id: string;
	title: string;
	artist: string;
	album: string;
	/** The still cover. */
	cover: string;
	/** A recording of Inès's lock screen playing this song. */
	video: string;
	poster: string;
	/** A line about the take. */
	note: string;
	/** The page's tint while this song plays (OKLCH hue). */
	hue: number;
};

export const songs: Song[] = [
	{
		id: "feel-good-inc",
		title: "Feel Good Inc.",
		artist: "Gorillaz",
		album: "Demon Days",
		cover: "/media/covers/demon-days-square.jpg",
		video: "/media/lock/feel-good.mp4",
		poster: "/media/lock/feel-good.jpg",
		note: "Demon Days, animated edge to edge behind the clock.",
		hue: 218,
	},
	{
		id: "blinding-lights",
		title: "Blinding Lights",
		artist: "The Weeknd",
		album: "After Hours",
		cover: "/media/covers/after-hours-square.jpg",
		video: "/media/lock/blinding-lights.mp4",
		poster: "/media/lock/blinding-lights.jpg",
		note: "After Hours, glowing away while you type your password.",
		hue: 48,
	},
	{
		id: "riptide",
		title: "Riptide",
		artist: "Vance Joy",
		album: "Dream Your Life Away",
		cover: "/media/covers/dream-your-life-away-square.jpg",
		video: "/media/lock/riptide.mp4",
		poster: "/media/lock/riptide.jpg",
		note: "Dream Your Life Away, sleeve and all. Lyrics are one tap away.",
		hue: 8,
	},
];
