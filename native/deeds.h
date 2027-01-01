// What the windows of all systems have in common: what they tell Blood.
#pragma once
#include <stdint.h>

// As in `src/window.blood`.
enum { NONE, SIZE, TURN, SLIDE, NEARER, GO_TO, HOME, PLAY, SEEK, COPY_CAMERA, SEEN, CLOSED, PRESS, DRAG, RELEASE, TAP, BACK, SET, BALL, MORE, NUMBERS, DUPLICATE, DELETE, UNDO, REDO, PUT, NEW, OPEN, RENAME, SCENES, SAY, STOP, WHO, FRESH, MAKE, JOB, COMPUTER, DETAILS, SUBJECT, FIELD, SIX, KEY, SUN, WORDS, PENCIL, HOLD, ASK, COMPARE, CIRCLE, VIEW, FLY, MODEL, EFFORT, DENOISER, SET_CAMERA, SOUND, SHOT, TITLING, SPOT };
// What is wanted of a shot, as in `src/cutting.blood`.
enum { PICK_SHOT, TRIM_SHOT, PLACE_SHOT, SPLIT_SHOT, ADD_SHOT, SHOT_LENGTH, SHOT_SOUND, OPEN_SHOT, TO_FILM, FADE_SHOT, FADE_OUT };
// And of a title over the film, as in `src/overlay.blood`.
enum { PICK_TITLE, MOVE_TITLE, ADD_TITLE, TITLE_WORDS, TITLE_SIZE, TITLE_PLACE };
// As in `src/wings.blood`.
enum { KEY_FORWARDS = 1, KEY_LEFT = 2, KEY_BACK = 4, KEY_RIGHT = 8, KEY_DOWN = 16, KEY_UP = 32, KEY_FAST = 64, KEY_LOOK_LEFT = 128, KEY_LOOK_RIGHT = 256, KEY_LOOK_UP = 512, KEY_LOOK_DOWN = 1024 };
static const uint32_t KEYS_MOVING = 63;
typedef struct { uint32_t kind, held; float x, y, dx, dy; } Deed;
