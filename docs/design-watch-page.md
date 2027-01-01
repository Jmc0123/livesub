# Design brief: watching inside LiveSub

Chosen on 1 January 2027: directions A and B, with a switch between them.

**Look.** A video player, not a browser. Black around the picture, one dark blue-grey bar (`#1B252B`), a blue start button. English in white, translation below it in yellow (`#FFD21F`), semibold.

| Layout | Captions | Bar |
| --- | --- | --- |
| A, on the video | No box, only a black outline. Can be dragged anywhere, and the place is remembered | Hidden while the video is enlarged. A tap brings it back for 4 seconds |
| B, below the video | A strip over the full width, left aligned. Does not move | Always visible, except on a phone in landscape |

**What matters most, in order**
1. The captions can be read over any picture.
2. The picture stays as large as possible.
3. Starting takes one tap.
4. The captions never disappear, also when the site's own full screen button is used.

**Avoid:** a box behind the captions in A, covering the picture in B, more than one row of buttons, and logging which video is watched.

**References:** film subtitles for A, and the Language Reactor player with its strip below the video for B.
