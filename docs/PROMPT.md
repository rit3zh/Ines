# macOS Animated Lock Screen — Architecture & Implementation

The goal is to create a visually seamless, native-feeling animated lock screen.

## 1. Animated Artwork — Background Layer

The animated artwork should be the primary visual element of the lock screen.

- Display the album's animated artwork as a large square in the center of the screen.
- Use `UIPortalBridge` / `_UIPortalView`-style portal mirroring to create matching visual reflections of the artwork on both the left and right sides.
- The center artwork should remain sharp and prominent.
- The left and right mirrored portals should extend outward, creating a continuous, immersive visual composition.
- Apply a soft progressive blur over the side reflections, blending them naturally into the rest of the screen.
- The progressive blur should cover the entire display, not look like isolated blur panels.
- Avoid visible seams, abrupt transitions, duplicated edges, or harsh boundaries between the central artwork and its mirrored extensions.

The final result should feel like an extension of the artwork rather than three separate images placed next to each other.

## 2. Lock Screen UI — Hide User Information

When the animated artwork experience becomes active, hide the standard macOS login information.

Specifically, suppress:

- User profile picture.
- Username and account identification.
- Standard login interface and unnecessary login prompts.
- Other default login-screen elements that interfere with the visual experience.

The only authentication-related elements that should remain visible are:

- The relevant text at the bottom of the player.
- Native Touch ID authentication.
- The enter-password interface when password authentication is requested.

Do not interfere with the actual authentication mechanism. Touch ID, password entry, and the underlying secure login process must continue to work normally.

Investigate how macOS renders its login interface and identify the appropriate private APIs or system-level mechanisms for selectively controlling its visibility.

## 3. Rendering Architecture — SkyLight / WindowServer

I don't think simply setting an animated image as the native macOS wallpaper will achieve the result we're after.

Investigate whether SkyLight can provide a full-screen rendering surface behind the lock-screen interface.

The objective is to:

- Render the animated artwork independently of the standard desktop wallpaper system.
- Cover the entire lock-screen display.
- Maintain smooth, continuous animation.
- Support seamless transitions between the normal lock screen and the custom artwork experience.
- Ensure that the rendering surface remains correctly positioned and sized across displays and different resolutions.
- Avoid unnecessary window recreation, flickering, and visible transitions between rendering states.

Investigate the relationship between `loginwindow`, SkyLight, WindowServer, and the macOS lock-screen rendering hierarchy.

Do not assume that a normal borderless fullscreen window is sufficient. Explore the actual system-level compositing architecture.

## 4. Now Playing Player — Liquid Glass Foreground

The animated artwork is the background. The Now Playing player should sit above it as a separate foreground layer.

Architecture:

1. Background: Animated album artwork.
2. Portal composition: Central square artwork with mirrored left/right extensions.
3. Blur composition: Full-screen progressive blur, particularly around the outer edges.
4. Foreground: Native-feeling Liquid Glass Now Playing player.

The player should:

- Use a genuine Liquid Glass appearance where possible.
- Have appropriate translucency and background sampling.
- Feel like part of macOS rather than a web-style overlay.
- Maintain clear text, album information, and playback controls.
- Have smooth native animations and transitions.

Avoid simply applying a static blur or translucent background to imitate Liquid Glass.

## 5. Transition & Animation

This is particularly important.

I want the transition into the custom lock screen to feel seamless.

Investigate whether SkyLight or lower-level WindowServer mechanisms can facilitate this.

The transition should:

- Smoothly introduce the animated artwork.
- Expand or reveal the central artwork and its mirrored sides.
- Gradually introduce the progressive blur.
- Reveal the Liquid Glass player on top.
- Avoid any black frames, wallpaper flashes, or login-window flickering.
- Preserve the animation continuously wherever technically possible.

The transition back to the standard macOS authentication interface should also be smooth.

## 6. Technical Investigation Before Implementation

Before committing to an architecture, investigate:

- `UIPortalBridge` and the underlying `_UIPortalView` implementation.
- Whether its portal-mirroring concept can be reproduced on macOS.
- SkyLight's capabilities for full-screen rendering and lock-screen composition.
- LoginWindow and WindowServer's view/window hierarchy.
- Private APIs for controlling login-screen UI visibility.
- Available progressive blur implementations and whether Apple's internal blur mechanisms can be reused.
- How to keep the background animation running smoothly without compromising authentication.

Private APIs are explicitly acceptable. This is a local, personal experiment.

Do not prematurely fall back to a conventional wallpaper implementation just because a public API does not expose the functionality.

**The priority is to achieve the intended visual experience and system-level integration, not to make the implementation suitable for public distribution.**

Start by investigating the existing project architecture and relevant macOS internals. Then propose the most viable rendering and compositing architecture before implementing it.
