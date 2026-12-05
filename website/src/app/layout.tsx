import type { Metadata, Viewport } from "next";
import "allo-font";
import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { site } from "@/lib/site";
import "./globals.css";

export const metadata: Metadata = {
	title: { default: "Inès · Your Mac has great taste in music", template: "%s · Inès" },
	description: site.description,
	keywords: ["macos", "music", "lock screen", "desktop", "album art", "animated", "lyrics", "spotify", "apple music", "mini player"],
	openGraph: { title: "Inès", description: site.description, type: "website", siteName: "Inès" },
	twitter: { card: "summary_large_image", title: "Inès", description: site.description },
	icons: { icon: "/favicon.svg", apple: "/ines-icon.png" },
};

export const viewport: Viewport = {
	themeColor: "#fbf6ec",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
	return (
		<html lang="en">
			<body className="flex min-h-dvh flex-col">
				<SiteHeader />
				<main className="flex flex-1 justify-center px-[6.25vw] pt-36 pb-16 sm:pt-44">{children}</main>
				<SiteFooter />
			</body>
		</html>
	);
}
