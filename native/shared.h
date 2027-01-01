// What the kernel and the bridges have to agree on. C, Objective-C, Metal and Slang all read it, so it is only macros.
#define KILN_SHARED

// Every kernel, by its name in the bridges and in `kernel.slang`. Those up to SOLID trace rays.
#define KERNELS(X) \
    X(INTEGRATE, integrateMain) X(FIRST_HIT, firstHitMain) X(DRAW, drawMain) X(CHOOSE, chooseMain) X(QUICK, quickMain) X(MEET, meetMain) X(ONWARD, onwardMain) X(ANSWER, answerMain) X(GLOW, glowMain) X(REACH, reachMain) X(SHARPEN, sharpenMain) X(TRACK, trackMain) X(GLIMPSE, glimpseMain) X(PEEK, peekMain) X(TRIM, trimMain) X(MEND, mendMain) X(ACCOUNT, accountMain) X(SHADE, shadeMain) X(GROUND, groundMain) X(LAMPLIGHT, lightMain) X(LAMPS, lampsMain) X(SPLIT, splitMain) X(RIM, rimMain) X(JOIN, joinMain) X(PIERCE, pierceMain) X(PIERCE_COATED, pierceCoatedMain) X(DOUBT, doubtMain) X(BEHIND, behindMain) X(MELT, meltMain) X(GLASS, glassMain) X(SEEK, seekMain) X(SEEK_ONE, seekOneMain) X(COAT, coatMain) X(STRIDE, strideMain) X(BLOCK, blockMain) X(BLOCK_ONE, blockOneMain) X(REST, restMain) X(SOLID, solidMain) \
    X(CLEAN_START, cleanStartMain) X(CLEAN_SPIKES, cleanSpikesMain) X(CLEAN_BLUR, cleanBlurMain) X(CLEAN_END, cleanEndMain) X(HAND_OUT, handOutMain) \
    X(SOFT_START, softStartMain) X(RECALL, recallMain) X(SOFT_BLUR, softBlurMain) X(GUESS, guessMain) X(CORNERS, cornersMain) X(PASTE, pasteMain) X(EVEN, evenMain) X(SHINE, shineMain) X(SHRINK, shrinkMain) \
    X(SURROUND, surroundMain) X(AGREE, agreeMain) X(CREASE, creaseMain) X(HOLLOWS, hollowMain) X(SOOTHE, sootheMain) \
    X(LENS_FAR, lensFarMain) X(LENS_SMALL, lensSmallMain) X(LENS_TILE, lensTileMain) X(LENS_REACH, lensReachMain) X(LENS_BLUR, lensBlurMain) X(LENS_END, lensEndMain) X(LENS_BACK, lensBackMain) X(SPILL_TAKE, spillTakeMain) X(SPILL_DOWN, spillDownMain) X(SPILL_UP, spillUpMain) \
    X(DEVELOP, developMain) X(GATHER, gatherMain) X(SET_OFF, setOffMain) X(TALLY, tallyMain) X(HARVEST, harvestMain) \
    X(VOTE, voteMain) X(EDGES, edgesMain) X(INK, inkMain)

// Every struct that crosses over, and its size in bytes. The kernel doesn't compile if one is off, and a test in
// `gpu_tests.blood` compares the fields with those in Blood.
#define STRUCTS(X) \
    X(Node, 64) X(Tri, 36) X(Normals, 12) X(Instance, 128) X(Material, 144) X(LightTri, 64) X(Paint, 36) X(Sheet, 16) X(Layer, 156) X(SkyCell, 12) \
    X(Unit, 16) X(Params, 304) X(First, 32) X(Pick, 8) X(Glint, 24) X(Clean, 16) X(Developer, 32) X(Drawing, 144) X(Dab, 16) X(Bulb, 140)

// Work groups: rays do best in small tiles and blurs in wider ones.
#define RAYS_WIDE 8
#define BLUR_WIDE 16
#define TALL 8
// Finished pictures on Apple's chips: the bytes of what is known of each path, see `stride`.
#define PATH_RAY 32
#define PATH_MET 20
#define PATH_WALK 92
#define PATH_ASKED 40
#define PATH_COAT 48
// Paths of `account` in a row.
#define ACCOUNT_WIDE 128
