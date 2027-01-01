// What the parts of the window on a Mac share: `window.m` has the window, the picture and its menus, `touch.m` what goes
// with a thing that is touched, `home.m` the app's tools and scenes, `talk.m` the agent, and `jobs.m` the films.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

#include "deeds.h"

void happened(uint32_t kind, float x, float y, float dx, float dy);
// `held` says which one, or whether shift is down.
void happened_to(uint32_t kind, uint32_t held, float x, float y, float dx, float dy);

NSString *text_of(const uint8_t *s, size_t n);
// Says something that is gone again after a few seconds.
void note(NSString *s);
NSView *glass(NSView *inside, CGFloat radius);
NSView *solid(NSView *inside);
NSStackView *row(NSArray<NSView *> *views, CGFloat gap, NSEdgeInsets room);
// Room around it that nothing squeezes.
NSView *padded(NSView *inside, CGFloat sides, CGFloat ends);
NSImage *symbol(NSString *name, NSString *says);
void present(NSView *v, BOOL yes);

// Puts the line, the knobs and the card over the picture. `low` keeps clear of the card.
void build_touch(NSView *over, NSView *picture, NSView *low);
// The card itself, whether it is out, and a round grip with a sign on it.
NSView *card_view(void);
BOOL card_out(void);
CALayer *grip(NSString *sign);
// Whether something is touched, for the menus.
void set_touching(BOOL yes);
// Whether someone is typing, and keys belong to that.
BOOL typing(void);

// Says that something happened, along with words.
void said(uint32_t kind, NSString *words, float x, float y, float dy);
void said_of(uint32_t kind, uint32_t held, NSString *words);
void told(Deed d, NSString *words);
// What is shown, to be released.
CGImageRef copy_picture(void);
// What is around a part of it, whose sides are 1, as a square of so many points.
NSImage *part_of_picture(NSRect part, CGFloat side);
// From RGBA, twice as many pixels as points.
NSImage *image_of(const uint8_t *rgba, size_t n, uint32_t w, uint32_t h);
NSColor *color_of(NSString *hex);
// The app's tools and its scenes.
void build_home(NSView *over, NSView *picture, NSStackView *low);
void leave_wall(void);
void hide_shelf(void);
void hide_tools(BOOL yes);
// Whether the pencil is in hand, or something is about to be circled, and showing that on its button.
BOOL writing(void);
void light_pencil(BOOL yes);
// How far they reach from the left, if they are there.
CGFloat tools_room(void);
void fit_shelf(void);
void choose_file(BOOL model);

// Every detail, on both sides.
void build_details(NSView *over, NSView *picture);
void toggle_details(void);
void find_setting(void);
BOOL details_open(void);
CGFloat details_left(void);
CGFloat details_right(void);
void fit_details(void);
// Moves what floats over the picture to where it can be seen, now that a panel opened or closed.
void make_room(void);

// Six versions of what is touched, or six looks for all of the picture.
void build_six(NSView *over, NSView *picture);
void ask_six(void);
void ask_looks(void);

// The film as small frames, with the keys of what one has in hand. `build_keys` has the controls under it.
NSView *build_strip(void);
NSView *build_keys(void);
void strip_shows(double time, double duration);
BOOL key_picked(void);
// The sound under it: the button that turns it off, what goes with the one that is picked, and a menu to add one.
NSView *build_speaker(void);
NSView *build_sounds(void);
NSMenu *build_sounds_menu(void);
// The shots of a film over it, and what goes with the one that is picked.
NSView *build_shots(void);
NSView *build_shot(void);
// The titles over those, which stay hidden while there are none, how tall they are, and what goes with the one that is picked.
NSView *build_titles(void);
NSView *build_title(void);
CGFloat titles_tall(void);
BOOL title_picked(void);
// Has the shot in hand fade in over a second, or no more if it does.
void fade_in(void);
BOOL film_open(void);
// A small frame of a shot, as a square of so many points. When there is another one, the list of shots has to show it.
NSImage *shot_photo(NSString *name, CGFloat side);
void renew_things(void);
BOOL shot_picked(void);
// The film that this scene was opened from, if it was.
NSString *film_before(void);
// Whether there is a film in the window has changed.
void film_changed(void);
void fit_tools(void);
void choose_shot(void);
BOOL sound_picked(void);
void choose_sound(void);
// Shows as many of the controls under the strip as there is room for.
void fit_keys(void);

// The sun, its way over the picture, and what goes with it.
void build_sun(NSView *over, NSView *picture, NSStackView *low);
void toggle_sun(void);
BOOL sun_open(void);

// The panel with the agent.
void build_talk(NSView *over, NSView *picture);
void toggle_talk(void);
BOOL talk_open(void);
BOOL talk_busy(void);
NSString *talk_name(void);
// The conversation as one text: its rows, and what is being thought or said right now.
NSScrollView *build_chat(NSView *picture, CGFloat width);
void chat_shows(NSArray<NSDictionary *> *rows, NSString *who, NSString *text);
void chat_live(NSString *who, NSString *text);
void chat_to_the_end(void);
// What one writes, with pictures above it.
NSView *build_message(NSView *picture, void (^when_changed)(void));
NSView *build_chips(void);
NSView *catching(NSView *inside);
BOOL message_ready(void);
void message_to(NSString *name);
void start_message(void);
void send_message(void);
// Whether there are pictures to paste, and the one that isn't a file yet as one.
BOOL has_pictures(NSPasteboard *p);
NSString *pasted_picture(NSPasteboard *p);
// Shows on its button whether something is about to be circled.
void light_circle(BOOL yes);
// How much of the right side it takes.
CGFloat talk_room(void);
// Moves the card aside if something else is there now.
void make_way(void);

// The agent's questions in the picture. Folding the open one says whether there was one.
void build_questions(NSView *over, NSView *picture);
void place_questions(void);
BOOL fold_question(void);

// Before and after.
void build_compare(NSView *over, NSView *picture, NSStackView *low);
void toggle_compare(void);
BOOL comparing(void);

// The cards of films and pictures in the making, and who still works in the background, if anyone does.
void build_jobs(NSView *over);
void place_jobs(void);
NSMenu *build_places(NSButton *film);
NSString *who_works(void);

// How one gets around. `key_bit` is what a key does, or nothing.
void build_controls(NSStackView *low);
uint32_t key_bit(unsigned short code);
void light_keys(uint32_t now);
BOOL controls_open(void);
void show_controls(BOOL yes);
// Makes way for something else, without anybody having closed it.
void put_controls_aside(void);
// Shows as much of it as there is room for.
void fit_controls(void);
// Whether someone has a mouse rather than a trackpad.
void hand_is(BOOL a_mouse);
