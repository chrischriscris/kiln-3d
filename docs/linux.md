# On Linux

    apt install clang git libvulkan-dev              # to build
    apt install libvulkan1 mesa-vulkan-drivers       # to run; NVIDIA cards need NVIDIA's own driver instead of Mesa
    apt install ffmpeg                               # for .mp4 films only
    apt install libgtk-4-dev libadwaita-1-dev && ./linux/headers.sh    # before building, for a program that has the window

- Unpack Blood outside the project folder: it compiles every `.blood` file it finds inside.
- Any graphics card with Vulkan 1.2 should do; so far tried on Intel's. No screen, X or Wayland needed, only access to `/dev/dri`.
- The [window](window.md#on-linux) needs GTK 4.14 and libadwaita 1.5 (Ubuntu 24.04, Fedora 40, Debian 13). All else works without them.
- Without a graphics card, Mesa's software driver does the work on the processor: a draft takes a second or so, not a
  tenth. The answer then has a warning, so a missing driver doesn't go unnoticed.
- With several cards, the fastest kind is used. `KILN_GPU=nvidia` picks one by a part of its name.
