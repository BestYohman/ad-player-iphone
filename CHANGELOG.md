# AD Player for iPhone - what changed

Each version below is a release on GitHub (Releases, "v1.5.3" and so on). The newest is also "AD Player (latest)".
Install with Sideloadly.

## 1.47.0 - 2027-01-01
- Letters down the left side of Movies and TV shows: press H to go to the ones starting with H (The, A and An are ignored), or slide a finger along them. VoiceOver goes on from the first title there. With the no-vision layout there's Jump to a letter at the top of the list. They show when the list is sorted by title. Needs the PC at 2.99.0.
- A movie's or episode's page shows which audio track and subtitles it will play with, and each can be changed there - also while it's playing.
- Subtitles: they can be turned on in the video now, from Audio and subtitles at the top. Low vision gets them in bigger letters. They show on the iPhone, not on a TV it's sent to with AirPlay.
- Listening to just the sound of a movie or episode: its audio track can be changed in Now playing. What plays on a TV: its audio track and subtitles too.
- The audio track and subtitles you choose for a title are kept, and used the next time it's played, sent to a TV or cast.

## 1.46.0 - 2026-12-29
- Skip openings by themselves is in Settings with a server that is only for listening too. AD Player Server 0.9.0 finds the openings of TV shows itself.

## 1.45.0 - 2026-12-27
- Fixed: a phone left paused could take a book, movie or episode back to its old place after you had gone on with it on another device.
- Play, after it has been paused for a while, looks for a newer place first and carries on from there. Needs the PC at 2.98.3.

## 1.44.0 - 2026-12-26
- With a server that has no videos, only sound to listen to (AD Player Server 0.5.2): the lists and buttons about videos and what has no audio description are gone - Shows without description, Requests, Video quality, Skip openings. It says finished and listening instead of watched and watching.
- A title that is only sound plays as sound, whatever Play on is set to on this phone.
- An mp3 is kept on the phone while it plays, like other sound, for when the connection is weak.

## 1.43.0 - 2026-12-25
- Admin, Add my own AD: send a described file you have for a movie or a TV episode - a sound file, a zip, or a whole described video - from the Files app. You check what it's for, then it is added like any other AD. Also on a movie's and a season's page in Admin, Library. Needs the PC at 2.98.0.

## 1.42.0 - 2026-12-23
- Control only opens Now playing, as if it played here: the name, the chapter, where it is, and the same buttons, with chapters, bookmarks and speed, plus Join to listen and Done controlling. You can look around meanwhile; Now playing on Home goes back to it.
- Fixed: playing together, after Pause and Play it started a little late: it was started early on purpose, then paused again just before everyone started.

## 1.41.0 - 2026-12-23
- Control only: when a play together partner (or your own TV) is playing something and you may control it, its card has Control only beside Join. You can play, pause, skip, change chapter or episode, and stop it from here without joining to listen. Two-finger double tap plays or pauses it. Who may is in Settings, Who can control playing together.
- With the PC at 2.95.0: what your partner plays counts in your History and Stats too, not only your place.

## 1.40.0 - 2026-12-23
- Play together partners, audiobooks: Save my place first. Before Keep me updated moves your place, where you were is kept as a bookmark. Off unless you turn it on (Play together partner in the book's actions).

## 1.39.0 - 2026-12-22
- A show's, movie's or episode's page in full vision: Favorite, Download, Watched, Partners and Delete are icons with one word each, in a row under Play. The icon is filled and coloured when it's a favorite, watched, downloaded or has a partner; a dot on Partners means someone is asking you.
- Favorite, Download and Watched are new on this page, and Ask for audio description when it has none. Download keeps the sound only, and says so first.
- Play and Play together are side by side, the same height.
- Low vision: Add to favorites, Mark as watched and Ask for audio description are on this page too, as big buttons.

## 1.38.0 - 2026-12-21
- Cast: a show's, movie's or episode's page lists the cast; choosing someone shows everything they're in - movies and shows, newest first, then the single episodes they were a guest in. With no vision it's at the end of About it.
- Skip intro: a button while a show's opening theme plays, for episodes whose opening Emby has found. Playing together it skips for everyone, and only whoever can control it has the button. With no vision it's the first button, and said once.
- Settings: Skip openings by themselves (off unless turned on; not while playing together).

## 1.37.0 - 2026-12-21
- Shows and seasons only partly described say how much - "5 percent described" - when VoiceOver reads them in the lists; a season with none says "without description".
- Search (shows and movies) has filters: only with audio description (on each time the app opens), what to look for (shows, movies or episodes), not watched, and genre.
- A book playing: Stop comes just before Previous chapter, and Add a bookmark here and Bookmarks right after the chapter buttons (Chapters after them).
- New with audio description: a show's new episodes are one card - the show and how many new episodes have description (the last 2 weeks); choosing it lists just those episodes. Movies stay one by one.

## 1.36.5 - 2026-12-21
- Play together: when playing a touch faster or slower doesn't close a small gap (a book's Dolby sound plays at its own speed on an iPhone), the phone stops trying and leaves it - within 0.3 s is close enough. It tries again if the gap grows past that.

## 1.36.4 - 2026-12-20
- Audiobooks: one download at a time - the next part is fetched onto the phone only once the part playing has loaded ahead from the PC (on slow Wi-Fi, a book in Atmos downloading two parts at once slowed the phone and everyone's play together).

## 1.36.3 - 2026-12-20
- Audiobooks in Dolby (Atmos editions) play their own sound, as the TV does: they start at once and keep the surround and Atmos, instead of waiting most of a minute while the PC converted each part. If a part won't play that way, the app says so and switches by itself to the PC's converted copy.

## 1.36.2 - 2026-12-20
- Play together: more of what the iPhone (and the Apple TV) does is written in the PC's log - where it goes and why, when it waits for the others, speed changes, stops to load and how long they last, each book part and where it plays from, and how long fetching the next ones took.

## 1.36.1 - 2026-12-20
- Audiobooks start in a second or two: the part it starts in plays straight from the PC, not after all 10 minutes of it are on the phone (half a minute for a book in Atmos, longer playing together); the next parts are still fetched onto the phone while it plays.
- Audiobooks: a book that's been upgraded, or played at another quality, no longer plays the parts kept on the phone from before.

## 1.36.0 - 2026-12-20
- Settings: Audio quality away from home - for audiobooks and listening to a show's audio description: Auto, Original, or 256 / 192 / 128 / 96 / 64 kbps. At home it's always the original sound. Auto plays the original, and one step lower for the rest of that book or show only if it keeps stopping to load (needs the PC's 2.88.0).
- Audiobooks in Dolby (Atmos editions): played from a 256 kbps copy, not 96 kbps; a show's audio description from its own track when it can be, not always 128 kbps.

## 1.35.3 - 2026-12-20
- Listening while the PC can't be reached: every minute is sent once it can be. Some could be lost or sent twice, and all of it was dropped when the PC was off behind its web address.
- Video: pressing Stop just as an episode ends stays stopped (the next one could start anyway); a video that can't be started says so instead of a silent black screen.
- Low vision: never makes text smaller than the iPhone's own text size.
- Downloads: a part that finished in the background while the phone was locked isn't downloaded again.

## 1.35.2 - 2026-12-19
- Playing together: after the phone has been asleep, it starts at the same moment as everyone else again (its clock stopped while asleep); pausing while it waits for the others to catch up stays paused; an odd start time from the PC can't close the app.
- Casting: an odd message from a Chromecast can't close the app.

## 1.35.1 - 2026-12-17
- Settings without sight: Downloads has what's on this phone (play or remove each), beside Download on Wi-Fi only.

## 1.35.0 - 2026-12-16
- Now playing (no vision): where it is and the time left go to the second ("1 hour 5 minutes 12 seconds in") and are read again every second, so they no longer stick (playing together, the time left could stay put until you left the screen) - and that line isn't read out each time it changes (Play, Pause and skips say where it is).

## 1.34.1 - 2026-12-16
- History and Stats without sight: in Settings, under "What you played".

## 1.34.0 - 2026-12-16
- Now playing (no vision): read top to bottom - its name first, then the chapter, how it's going and where it is (swipe up or down for 30 seconds), and the time left (and when it ends); the buttons after that, then who's playing together.
- Playing together: one Stop - whoever controls it is asked whether it's just them or everyone; the Leave button and Where am I? are gone (Siri's "Where am I" stays).

## 1.33.0 - 2026-12-16
- History (in Settings): what you played, a day at a time - each title once with its time that day; open it for when, how long, on which device and who with. (Needs the PC's 2.80.0.)
- Stats (in Settings): a week, a month or a year, and the ones before - the time played with a chart, books, films and TV with the most played, time played together, and highlights.
- Admins: anyone's history and stats in Admin, Server.

## 1.32.0 - 2026-12-16
- Play together partners: Keep me updated starts on for both (the PC's 2.79.0) - and turning it on catches you up at once.
- Playing together: what this phone does to get ready (each piece of a book, when it's ready, any error) goes to the PC's log, to find where it can get stuck saying "loading" while it plays.

## 1.31.1 - 2026-12-14
- Home: when the TV is playing something there's a Join for (a partner's, or someone else's), only the Join shows - not the TV's Now playing as well.

## 1.31.0 - 2026-12-14
- Playing together: the audio starts in a few seconds wherever everyone is - the PC makes it on the go from there, instead of the whole audio being made and downloaded first. Skipping somewhere not made yet takes a few seconds. (Needs the PC's 2.77.0.)

## 1.30.0 - 2026-12-14
- Play together partners: on a show's or film's page, or a book's or title's About page, "Play together partner" asks someone to be your partner for it (it starts when they say yes - the answer is on Home, with a notification). Whenever either of you plays it, the other gets a Join and a notification, and joins in step without it stopping. "Keep me updated" (each chooses): your place follows your partner's, whoever is further on, whether you play together or not.
- A book or audio description playing on this phone alone can be joined by your partner: it carries on here as it is, playing together.
- Playing together: when someone stops it for everyone, this phone ends straight away instead of first trying to join it again.

## 1.29.0 - 2026-12-14
- Audiobooks listened to while the PC couldn't be reached (a downloaded book, with no connection) now count in Audiobookshelf: the app keeps a note of the listening and sends it once the PC can be reached, and it's added as a listening session on the day it happened.

## 1.28.0 - 2026-12-14
- Playing together: the line at the top says who paused it - "Paused by Jen" - also when someone pauses just themselves (when someone else controls it), instead of still saying "Playing with" them. The others don't wait for, or go back to, someone paused just themselves. "What happened" is gone.

## 1.27.0 - 2026-12-14
- Pressing play again after a pause sends the place to the PC straight away, so Emby shows it playing again at once (it could take up to half a minute).

## 1.26.0 - 2026-12-14
- Fixed: a downloaded book from before chapter numbers came from the PC numbered every part, the opening credits too. Its chapters are now numbered the same way as the rest: no number for the opening or end credits, and Chapter One is chapter 1.

## 1.25.0 - 2026-12-13
Playing together:
- **Only the one who started it controls it** (on any of their devices): Play, Pause, skips, the next episode, the speed and Stop for everyone. They can let someone else too, from the buttons under the people - this time, or always. Settings: "Who can control playing together" keeps the people always let. For anyone else, Pause pauses just them and Play catches them up; Stop leaves.
- **Starting it from what plays on the iPhone doesn't pause it** (or load it again): it carries on, and whoever joins loads a little ahead and starts as it gets there.
- **Starts land together**: the iPhone learns how long it takes to really get going after being told to play, and is told that much early.
- **Away from home: calmer timing** - nothing is done about less than half a second. At home it keeps as close as before.
- Needs the PC's 2.71.0.

## 1.24.0 - 2026-12-11
- **Video quality** (Settings): Auto, Original, and every size and bitrate from 4K (200 down to 40 Mbps) and 1080p (60 down to 4 Mbps) to 720p, 480p, 360p, 240p and 144p. Before, the iPhone always got the PC's setting. Kept on this iPhone; changing it while a video plays restarts it at the new quality from the same place.
- **Original**: the file as it is, when the iPhone can play it; otherwise made at the file's own size and bitrate.
- **Auto at home is at least 1080p at 20 Mbps**; away from home it's the PC's setting, as before.
- Needs the PC's 2.69.0.

## 1.23.0 - 2026-12-11
- **Shows and movies start with: audio description (when they have it) or the usual sound track** - in Settings, Sound. Before, the iPhone always started with audio description. A sound track chosen while playing still comes first.
- **Sound language**: play in a chosen language when the show or movie has it (English, Spanish, French and others), even when it isn't the one it starts with. With audio description chosen: audio description in that language, then the usual sound track in that language, then audio description in any language. "As the movie or show has it" is as before.
- Both are kept on the PC for each person, so the web page and the Android app have the same. Casting, sending to a TV and playing together follow them too (playing together: everyone starts with the sound track of the one who started it).
- Needs the PC's 2.68.0.

## 1.22.1 - 2026-12-11
- **Leaving home with the app open moves to the away address by itself.** If the home address doesn't answer within a few seconds, the app moves to the address typed in at once and tries again there, instead of waiting until it's closed and opened again; it also checks every 30 seconds while at home. Playing carries on at the new address.

## 1.22.0 - 2026-12-09
- **Titles in lists** (Settings): choose what a book, show or movie in a list has - its actions when swiping up or down with VoiceOver, and the buttons under it. Books: About it, Play together, Start over, Chapters, Bookmarks, Download, Mark as finished, Delete. Shows and movies: About it, Play together, Start over, Mark as watched, Download, Favorite, Ask for audio description, Delete. It's kept on the PC for each person, so the web page and the Android app have the same. Until it's changed, a title has what it had (plus About it).
- **Choosing a title starts it, or opens its About page** - chosen separately for books and for shows and movies.
- **About page** for a movie, show, episode or book: what it is, read top to bottom - a show's seasons and episodes, rating, kind, whether it has audio description, the synopsis, who's in it and who directed it; a book's author, narrator, series, length, how far she's got, its description, kind and publisher - then every button for it, Delete included for those allowed to.
- Books can be marked as finished (or not finished - it starts again from the beginning).
- Needs the PC's 2.67.0.

## 1.21.0 - 2026-12-09
- **Delete, for those allowed to.** Shows and movies for someone Emby lets delete (a movie, an episode, a whole season or a whole show); books for someone Audiobookshelf lets delete (a book, a whole series, or everything by an author). It's only where something is opened, never on the lists: on a show's, movie's or episode's page, at the top of a show's seasons and of a season's episodes, at the top of a series' or an author's books, and in Now playing for the book that's open (it stops first). "Delete…" first asks what to delete, with how many episodes or books each choice is, then asks once more, naming it, before anything goes. The files are removed from the drive. Needs the PC's 2.65.0.
- **Playing together keeps closer:** a gap of 0.05 seconds is now evened out (it was 0.1 seconds, which can be heard as an echo in the same room).
- **This phone's timing with the TV.** Playing together with a TV, the playing-together controls have "This phone's timing with <TV>": earlier or later by 0.1 or half a second, or back to as it was - heard at once, and kept on the phone for that TV.
- Needs the PC's 2.66.0.

## 1.20.0 - 2026-12-06
- **Audiobook chapters.** The opening and end credits aren't counted as chapters any more: the book's first real chapter is Chapter 1, and the credits are said by name ("Opening credits") - when playing, in the chapter list, when casting and playing together. Needs the PC's 2.55.0 (with an older PC it numbers every part, as before).

## 1.19.0 - 2026-12-06
- **Back to the season.** While an episode plays, Now playing has "Back to <show>, Season <n>" at the top (VoiceOver's escape, the two-finger scrub, does the same): it opens that season's episodes with VoiceOver on the one playing, and it carries on playing. With no vision, an episode that finishes on the phone leaves you on its season's episodes.
- **Watched.** "Mark as watched" / "Mark as not watched" on episodes and movies (a VoiceOver action on the row, and a button), and on a season for every episode in it. Stopping in the last tenth of an episode or movie (the end credits) marks it watched, as Emby does.
- **Play together while playing.** "Play together" in Now playing while you play alone on the phone: it carries on from where you are and asks who to invite.
- Needs the PC's 2.53.0.

## 1.18.0 - 2026-12-05
- **Play on a TV's AD Player.** A TV with the AD Player app on it is listed once under Play on, as "<TV> – AD Player" (its Cast entry is left off). Choosing it, the AD Player opens on the TV by itself, full screen, and plays it there - never in Emby; this phone is its remote. Needs the PC's 2.50.0, and AD Player for Android 1.23.0 on the TV.

## 1.17.2 - 2026-12-05
- **On TestFlight.** The app is now also sent to TestFlight with every new version, signed with your Apple developer account: install it from the TestFlight app - no more re-signing every 7 days with Sideloadly. (The Sideloadly download stays under Releases for now.)

## 1.17.1 - 2026-12-04
- Play together: joining even a third of a second behind the others now makes the one jump to them (before, under a second and a half was caught up slowly, with an echo at the start). Needs the PC's 2.49.2.

## 1.17.0 - 2026-12-04
- **Play together: joining in one go.** Joining while the others are playing, the iPhone goes a little ahead of them (by how long loading takes it - longer on mobile data) and starts right as they get there, instead of jumping two or three times and landing behind each time (the echo at the start).
- Play together: the ping is only sent once it has been measured, and the PC's log names the iPhone ("Ann's iPhone").

## 1.16.0 - 2026-12-04
- **Admin: the Library** (Settings, Admin - for the PC's admins), as the app's own screens:
  - Every movie and show, with search, With AD / Missing AD, Movies / TV, and four orders.
  - A movie: its details and AD, Search AudioVault and Screen Lounge (pick a version to download), redo with the saved AD file, describe with AI, remove an AD track that has no description, redo or delete AI AD, allow stereo.
  - A show: each season and its episodes - get AD from Dropbox, redo with the saved file, describe with AI, remove the AD track - for one episode or all without AD; search AudioVault for a season or the whole show; the show's Dropbox link (paste it, or find it on Screen Lounge).
  - Unfinished downloads, the AD sync check (start, pause, fix), Redo for 5.1 AD and Recorded TV.
- The admin screens can now have text boxes and tick lists, so the rest of the admin (Settings) comes with the PC's own update.

## 1.15.0 - 2026-12-04
- **More of the admin in the app** (Settings, Admin - for the PC's admins), still as the app's own screens. Admin opens a menu:
  - **Status and queue**, as before.
  - **Waiting lists:** AudioVault (with Download now and Remove), what was downloaded today, the Episode waitlist and the files waiting for a 5.1 copy (process in stereo, or take off the list).
  - **Issues:** downloads waiting for your approval (pick the video they go with, or reject), AudioVault matches that didn't fit, and files that failed (try again).
  - **History:** everything processed, with search, Movies / TV / Recorded TV, done or failed, newest, oldest or by name; Reprocess or Try again.
  - **Worker PCs:** what each is doing; pause, resume, wake, give back, and its settings.
  - **Requests** from the AD Player: look again or remove.
  - **Log and status:** the live log, recent problems, the last backup (and Back up now) and the web addresses.
- The PC describes each section and the app draws it, so later parts of the admin come to the app with the PC's own updates.

## 1.14.0 - 2026-12-04
- **Admin in the app:** someone set as an admin on the PC (Settings on the PC, AD Player: Admins) gets **Admin** in Settings - the PC app's status and queue as the app's own screen, not a web page:
  - What it's doing and how far, the scanner, today's AudioVault count, and a warning when the last backup didn't save.
  - Start, Stop, Stop after the current file, switch auto-scan, and restart the app on the PC.
  - The queue: touch and hold a file (or use the VoiceOver actions) to cancel, remove, run again, or move it to the top, up or down; swipe to cancel.
  - It works at home and away, with the sign-in the app already has.
- Needs the PC on the new Rust version of the app (the Python version doesn't offer it, so Admin doesn't show).

## 1.13.0 - 2026-12-04
- **Play together keeps everyone closer in step:**
  - Starting, and going on after a pause, a skip or a wait: every phone gets ready at the same place and starts at the same moment, which the PC sets a moment ahead so every phone has heard it. Before, each phone started when it next asked, up to a second apart.
  - The iPhone works out the PC's clock from its quickest beats, so it knows where the others are at any moment and checks itself four times a second.
  - Differences under a tenth of a second are left alone. Up to a second is evened out by playing 1% to 3% faster or slower until it's within three hundredths of a second - the voices sound the same. An iPhone that was behind now catches up this way too.
  - More than a second ahead: it waits for the others and goes again right when they reach it.
  - Each person's ping shows by their name in Play together.
- Needs the PC on version 2.48.79 or newer for the new timing; with an older PC it keeps in step the old way.

## 1.12.0 - 2026-12-03
- **Google Cast:** a Chromecast or Google TV on the network the phone is on - at home, or at someone else's house - shows up under Play on (its name, then "(Cast)"). A show or movie plays there with audio description, and an audiobook plays there too.
  - The Cast device gets the video or book straight from the PC; the phone is its remote: play, pause, back and forward, next episode or chapter, Stop and the Cast device's own volume. Your place is saved every 30 seconds and when you pause or stop, and an episode that finishes goes on to the next one (while the app is open).
  - The first time, the iPhone asks to find devices on the local network: allow it.
- **AirPlay under Play on:** "AirPlay - an Apple TV or AirPlay TV" plays a show or movie (with audio description) from this phone, sent on to the Apple TV or AirPlay TV chosen with the AirPlay button in Now playing - on any network. An audiobook goes there too. The audio-only layout has its own buttons for it in Now playing.
- Needs the PC on version 2.48.62 or newer.

## 1.11.2 - 2026-11-24
- **Server settings:** whoever runs the AD Player Server (its admins, and the people picked in its Settings) has Server settings in Settings. It opens the server's own page inside the app - AD files, the queue, people and the settings - already signed in.

## 1.11.1 - 2026-11-23
- **Settings:** "Settings" inside the Settings tab is now called "The PC and downloads" (it no longer opens a page inside a page).
- **The audio-only layout's Settings** has How you see the screen, to change to low or full vision from there.
- **Fixes:** the video stops when the app goes to the sign-in or to another PC; starting a video and then pressing Stop quickly no longer starts it anyway; the sound is let go when the video stops.

## 1.11.0 - 2026-11-23
- **Settings** (with a gear) instead of You, in the tabs at the bottom.
- **A movie's, show's or episode's page:** the picture at the top fades into the page. An episode's picture is the one from that episode, and its show and its season and episode are bold above its name (not again at the top of the screen).
- **AD Player for Apple TV** is new: it's built from the same code, as its own app (see README-TV.md).

## 1.10.0 - 2026-11-23
- **How do you see the screen?** asked at the first sign-in, as on the web page and Android (needs the PC's app 2.31.0). No vision keeps the VoiceOver layout as it was. Low and full vision get the poster layout: Home with Continue watching, New with audio description, New TV shows and New movies; Shows, Movies, Books and You tabs; a page for each show and movie. Low vision: bigger text, dark, light or yellow on black, and posters can be turned off.
- **The video on the phone** (low and full vision): with the audio description first, a choice of sound track, AirPlay, and Stats for nerds (the picture, dropped frames, the connection, and from the PC whether it's copied or remade and why).
- **Play together:** choose who to invite. Invitations come with Join and Not now (and a notification while something plays in the background). A line says what's going on, with who's in it and what each person's phone is doing, and What happened.
- **Your TV on your phone:** while the TV app plays something signed in as you, "Your TV is playing ... - Join" carries it on here, in step with the TV (needs the PC's app 2.45.0).
- **Play on:** the ones used last come first; Chromecast and Apple TV are listed (an Apple TV that asks is paired once with its code).

## 1.9.0 - 2026-11-19
- VoiceOver: each episode, movie, book and download is one stop. Play together, Start over, Download, Favorites, Ask for audio description and Remove are actions - swipe up or down. The buttons are still on the screen.
- Magic Tap (two-finger double tap) plays and pauses, on the phone, together or on the TV.
- The escape gesture (two-finger scrub) closes Now playing, Settings, Sort and filter, and Chapters.
- Now playing: swipe up or down on the place to go forward or back 30 seconds; it reads "12 minutes of 45 minutes".
- Each part of Home and the lists is a heading, for the rotor.
- Messages wait for VoiceOver to finish speaking instead of cutting it off.
- Sign out and Remove a download ask first.
- When the PC can't be reached, Shows / Movies in progress says so instead of "Nothing in progress".
- TV Play / Pause changes straight away, so a second press doesn't send the same again.
- Lists load once, with the saved sort, and aren't loaded again when going back (unless they're 5 minutes old, or pulled down).
- Large text: the buttons under a row go one under another when they don't fit.
- Siri and Shortcuts: "Play in AD Player" (Siri asks what - a show plays its next episode), "Resume AD Player", "Where am I in AD Player".
- Headphone buttons, the car and the lock screen: next and previous are forward and back 30 seconds. Play with nothing loaded carries on with the last thing played.
- Headphones out or Bluetooth lost: it pauses (for everyone when together). Calls and Siri: it pauses and keeps the place, and carries on afterwards only if it was playing.
- Her place is kept whenever it pauses and when the app closes, and sent to the PC when there's a connection.
- Play together: Stop for everyone asks first; nothing plays until the PC says where; it joins again by itself after a drop ("Back with the others"); swiping the app away while paused leaves the room.
- "No audio description - playing the soundtrack" when an item has none.
- Safer connections: at home the PC's own address is only used once it proves it's this PC; https everywhere else; no cookies; the sign-in kept on this phone only.
- Downloads carry on after a stop, check there's room on the phone, and can be set to Wi-Fi only (Settings).
- Sign-outs are sent to the PC later when there's no connection.

## 1.8.0 - 2026-11-06
- Downloads: a Download button beside each episode, movie and audiobook keeps it on the phone, to play with no connection. For episodes and movies it keeps the audio description (or the soundtrack when there is none).
- Downloads carry on in the background, even with the app closed, and pick up again when the app opens.
- Home has Downloads: what's on the phone and how far each one has got; tap one to play it, or Remove it.
- A downloaded one plays from the phone even when it's chosen from a list, and its place is sent to the PC once there's a connection.

## 1.7.0 - 2026-11-06
- A Play together button beside each Play (episodes, movies, books) instead of the Play together switch. With a TV chosen, Play together moves to the phone by itself.
- The lists are called Shows / Movies with description and Shows / Movies without description.
- Sort and filter on the shows and movies lists: sort by, order, watched, favorites only, genre, parental rating, year. Kept for each list.
- Home at the bottom of every screen, to go straight back to the start.
- Fixed: an episode or movie without audio description closed instead of playing - it plays its soundtrack now.

## 1.6.0 - 2026-11-06
- Home has the same layout as the AD Player web page: TV (Play on, Refresh the TV list), then Play - Audiobooks, Shows or Movies - and that one's search and lists.
- Shows and Movies: Search, All shows / All movies, Favorites, Shows / Movies without audio description, Requests for audio description, and the ones in progress.
- Audiobooks: Search, All books, Series, Authors, and Continue listening.
- Add to favorites, and Ask for audio description for ones without it - as on the web page.
- A "You" part at the end: who is signed in, Settings, Sign out.

## 1.5.3 - 2026-11-04
- The new square AD logo as the app icon.

## 1.5.2 - 2026-11-02
- When the PC can't be reached, it says why: mobile data turned off for the app, no internet, or the address not found.
- On the home Wi-Fi it uses the PC's home address by itself, and keeps the web address for away from home.
- Connect finishes straight away; the lists load after.

## 1.5.1 - 2026-11-02
- Saved places carry when they were saved, so the newest wins; places saved with no connection are sent when it's back.

## 1.5 - 2026-11-02
- Audiobook bookmarks (Audiobookshelf's own): add, list, jump to, rename, remove - with VoiceOver actions.

## 1.4.1 - 2026-11-01
- A web address is used just as typed (port 5021 is only added to the PC's own address).

## 1.4 - 2026-10-30
- Play together: Stop stops everyone, nobody is skipped ahead, it waits after a skip, and the audio is on the phone before it starts.
- Books are fetched a piece at a time, so they start quickly.

## 1.3 - 2026-10-29
- Headphone delay when playing together; adplayer://join links open the Join button.

## 1.2 - 2026-10-29
- Signing in, connecting straight to the PC on the home Wi-Fi, Play together, and staying up on phone networks.

## 1.1 - 2026-10-23
- Audiobooks from Audiobookshelf.

## 1.0 - 2026-10-20
- First version: play the audio description on the iPhone or a TV, made for VoiceOver.
