// Hands buffers to Vulkan and runs the kernels. Has the same functions as `metal.m`.
// One scene and one device per process, so state lives in file statics, and nothing is in flight between calls.
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include <dlfcn.h>
#include <stdlib.h>
#include "bridge.h"
#include "oidn.h"

// The compiled kernels go into the binary as they are.
#include "kernel_spv.h"
#ifdef __APPLE__
#define SYM(name) "_" name
__asm__(".const_data\n");
#else
#define SYM(name) name
__asm__(".section .rodata\n");
#endif
__asm__(".globl " SYM("kiln_spv") "\n.balign 16\n" SYM("kiln_spv") ":\n.incbin \"kernel.spv\"\n.globl " SYM("kiln_spv_end") "\n" SYM("kiln_spv_end") ":\n.byte 0\n.text\n");
extern const uint32_t kiln_spv[], kiln_spv_end[];

#define BINDINGS 20
// Kernels in one submission, and the room for each one's parameters. Multiples of 256 suit every device's alignment.
#define JOBS 64
#define JOB_SIZE 512
_Static_assert(Params_SIZE <= JOB_SIZE && Drawing_SIZE <= JOB_SIZE, "parameters would run into those of the next kernel");
#define STAGE_SIZE ((size_t)32 << 20)

#define FUNCTIONS(X) \
    X(vkDestroyInstance) X(vkEnumeratePhysicalDevices) X(vkGetPhysicalDeviceProperties) X(vkGetPhysicalDeviceProperties2) X(vkGetPhysicalDeviceFeatures2) \
    X(vkGetPhysicalDeviceMemoryProperties) X(vkGetPhysicalDeviceQueueFamilyProperties) X(vkEnumerateDeviceExtensionProperties) X(vkCreateDevice) \
    X(vkGetDeviceQueue) X(vkCreateBuffer) X(vkDestroyBuffer) X(vkGetBufferMemoryRequirements) X(vkAllocateMemory) X(vkFreeMemory) X(vkBindBufferMemory) \
    X(vkMapMemory) X(vkCreateShaderModule) X(vkCreateDescriptorSetLayout) X(vkCreatePipelineLayout) X(vkCreateComputePipelines) X(vkCreateDescriptorPool) \
    X(vkResetDescriptorPool) X(vkAllocateDescriptorSets) X(vkUpdateDescriptorSets) X(vkCreateCommandPool) X(vkAllocateCommandBuffers) X(vkResetCommandPool) \
    X(vkBeginCommandBuffer) X(vkEndCommandBuffer) X(vkCreateFence) X(vkResetFences) X(vkWaitForFences) X(vkQueueSubmit) \
    X(vkCmdBindPipeline) X(vkCmdBindDescriptorSets) X(vkCmdDispatch) X(vkCmdDispatchIndirect) X(vkCmdPipelineBarrier) X(vkCmdCopyBuffer) X(vkCmdFillBuffer) \
    X(vkCreateImage) X(vkDestroyImage) X(vkGetImageMemoryRequirements) X(vkBindImageMemory) X(vkCreateImageView) X(vkDestroyImageView) X(vkCreateRenderPass) X(vkCreateFramebuffer) X(vkDestroyFramebuffer) \
    X(vkCreateGraphicsPipelines) X(vkCmdBeginRenderPass) X(vkCmdEndRenderPass) X(vkCmdDraw) X(vkCmdSetViewport) X(vkCmdSetScissor) X(vkCmdCopyImageToBuffer)
#define X(name) static PFN_##name name;
FUNCTIONS(X)
#undef X

// `map` is there when the processor can write to it directly, and `quick` says that it can read from it fast as well.
typedef struct { VkBuffer id; VkDeviceMemory memory; uint8_t *map; size_t size; bool quick; } Buffer;
// What a buffer is for: written by us, read by us, or only for the GPU.
typedef enum { SENT, READ, PRIVATE, STAGE } Use;

static VkInstance instance;
static VkPhysicalDevice gpu;
static VkPhysicalDeviceProperties about;
static VkPhysicalDeviceMemoryProperties kinds;
static VkDevice device;
static VkQueue queue;
static VkShaderModule module;
static VkDescriptorSetLayout set_layout;
static VkPipelineLayout layout;
static VkDescriptorPool sets;
static VkCommandPool pool;
static VkCommandBuffer cb;
static VkFence fence;
static uint32_t jobs;         // kernels recorded since the last submission
static VkResult trouble;      // the first thing that went wrong since then

// Kernels that trace come in several versions; see `RICH` in the kernel. Each is built when it is first needed.
static VkPipeline pipes[MIXES][PIPES];
static uint32_t mix;

static Buffer scene[SCENE], film, rays, guides[2], scratch[3], pixels, slots, units, counts, uniforms, stage, cover, lines, dabs, few, bits, masks, drawing;
static Buffer *clean;         // the scratch buffer that holds the smooth film, if there is one
static bool counted;
static uint32_t film_width, film_height;
static bool sharp;            // whether `sharpen` made what is on the film
static const Buffer *little;  // the same as small as the light of it
// While things move, the light is traced on one film and the picture made on another. Here is the one that isn't in use.
#define ITS_FILM {&film, &guides[0], &guides[1], &scratch[0], &scratch[1], &scratch[2], &pixels, &counts, &cover, &lines, &dabs, &few, &bits}
enum { FILM = 13, ROOM = 10 };    // `ROOM` is where `dabs` is
static struct { Buffer all[FILM]; uint32_t w, h; } other;
static Buffer past[2], eye;   // the light of the picture before, and room for that of the next one
static Buffer chosen, moved;  // which pixels get new light, and how far what they show has come
static Buffer stood, bore;    // where instances stood then, and what the triangles were
static bool rebent;           // whether they have changed since
// What the camera sees, for `look` in the kernel, and what it is drawn with.
static Buffer seen[VIEWS];
static const Buffer *known_seen = &scene[NODES];   // the one for the kernels that come next
static bool draws;            // whether the queue takes drawing as well
typedef struct { VkImage id; VkDeviceMemory memory; VkImageView view; } Image;
static Image what, depth;
static VkFramebuffer canvas;
static uint32_t canvas_width, canvas_height;
static VkRenderPass pass;
static VkPipeline drawer;

static int32_t failed(uint8_t *err, size_t cap, VkResult r) {
    if (r == VK_ERROR_DEVICE_LOST) return fail(err, cap, "the GPU stopped; its driver may have run out of patience or memory, or `--without all` may help");
    if (r == VK_ERROR_OUT_OF_DEVICE_MEMORY || r == VK_ERROR_OUT_OF_HOST_MEMORY) return fail(err, cap, "out of GPU memory");
    char s[96];
    snprintf(s, sizeof s, "the GPU reported Vulkan error %d; `--without all` may help", r);
    return fail(err, cap, s);
}

// ---- Buffers

static void drop(Buffer *b) {
    if (b->id) vkDestroyBuffer(device, b->id, NULL);
    if (b->memory) vkFreeMemory(device, b->memory, NULL);
    *b = (Buffer){0};
}

// Graphics cards have fast memory of their own, and often let us write into it. Some let us into a small part of it
// only, which others need as well.
static bool local_and_open(uint32_t type) {
    VkMemoryPropertyFlags f = kinds.memoryTypes[type].propertyFlags, both = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    return (f & both) == both;
}
static bool is_window(uint32_t type) { return local_and_open(type) && kinds.memoryHeaps[kinds.memoryTypes[type].heapIndex].size <= (VkDeviceSize)512 << 20; }

// How well a kind of memory suits a use, 0 for not at all.
static int suits(uint32_t type, Use use) {
    VkMemoryPropertyFlags f = kinds.memoryTypes[type].propertyFlags;
    bool local = f & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, cached = f & VK_MEMORY_PROPERTY_HOST_CACHED_BIT;
    bool open = (f & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) && (f & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    if (f & (VK_MEMORY_PROPERTY_PROTECTED_BIT | VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT | 0x40 | 0x80)) return 0;   // also skips AMD's uncached kinds
    if (use == STAGE) return open ? 1 + (cached ? 2 : 0) + (local ? 0 : 1) : 0;
    if (!(shortcuts & DIRECT_MEMORY) && open) return local ? 2 : 1;
    if (use == PRIVATE) return 1 + (local ? 8 : 0) + (open ? 0 : 1);
    return 1 + (local && !is_window(type) ? 8 : 0) + (open ? 2 : 0) + (open && cached == (use == READ) ? 1 : 0);
}

static bool make(Buffer *b, size_t size, Use use) {
    drop(b);
    // The spec wants sizes above 0, and fills in whole words.
    size = size < 16 ? 16 : (size + 15) / 16 * 16;
    VkBufferUsageFlags usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    if (use == STAGE) usage |= VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT;
    else if (size > about.limits.maxStorageBufferRange) return false;
    if (vkCreateBuffer(device, &(VkBufferCreateInfo){.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = size, .usage = usage}, NULL, &b->id)) return false;
    VkMemoryRequirements need;
    vkGetBufferMemoryRequirements(device, b->id, &need);
    uint32_t left = need.memoryTypeBits;
    // The best kind may be full, so go on to the next.
    while (true) {
        int best = 0;
        uint32_t type = 0;
        for (uint32_t i = 0; i < kinds.memoryTypeCount; i++) if (left >> i & 1 && suits(i, use) > best) { best = suits(i, use); type = i; }
        if (!best) { drop(b); return false; }
        left &= ~(1u << type);
        if (vkAllocateMemory(device, &(VkMemoryAllocateInfo){.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = need.size, .memoryTypeIndex = type}, NULL, &b->memory)) { b->memory = VK_NULL_HANDLE; continue; }
        VkMemoryPropertyFlags f = kinds.memoryTypes[type].propertyFlags, open = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        bool mapped = (f & open) == open && use != PRIVATE && (use == STAGE || shortcuts & DIRECT_MEMORY);
        void *map = NULL;
        if (vkBindBufferMemory(device, b->id, b->memory, 0) || (mapped && vkMapMemory(device, b->memory, 0, VK_WHOLE_SIZE, 0, &map))) { drop(b); return false; }
        b->map = map;
        b->quick = map && f & VK_MEMORY_PROPERTY_HOST_CACHED_BIT;
        b->size = size;
        return true;
    }
}

// ---- Commands

static void note(VkResult r) { if (!trouble) trouble = r; }

static void start(void) {
    jobs = 0;
    note(vkResetCommandPool(device, pool, 0));
    note(vkResetDescriptorPool(device, sets, 0));
    note(vkBeginCommandBuffer(cb, &(VkCommandBufferBeginInfo){.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT}));
}

// Whatever comes next, on the GPU or here, sees what was written before.
static void settle(void) {
    VkMemoryBarrier b = {.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER, .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT | VK_ACCESS_HOST_READ_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT};
    VkPipelineStageFlags work = VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT;
    vkCmdPipelineBarrier(cb, work, work | VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT, 0, 1, &b, 0, NULL, 0, NULL);
}

static VkResult finish(void) {
    note(vkEndCommandBuffer(cb));
    if (!trouble) note(vkResetFences(device, 1, &fence));
    if (!trouble) note(vkQueueSubmit(queue, 1, &(VkSubmitInfo){.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &cb}, fence));
    if (!trouble) note(vkWaitForFences(device, 1, &fence, VK_TRUE, UINT64_MAX));
    VkResult r = trouble;
    trouble = VK_SUCCESS;
    if (r) forget_drawn();
    return r;
}

static bool put(Buffer *b, size_t at, const void *data, size_t len) {
    if (!len) return true;
    if (b->map) { memcpy(b->map + at, data, len); return true; }
    if (!stage.id && !make(&stage, STAGE_SIZE, STAGE)) return false;
    // Copies count in whole words, and everything sent is made of them.
    for (size_t done = 0, n; done < len; done += n) {
        n = len - done < STAGE_SIZE ? len - done : STAGE_SIZE;
        memcpy(stage.map, (const uint8_t *)data + done, n);
        start();
        vkCmdCopyBuffer(cb, stage.id, b->id, 1, &(VkBufferCopy){0, at + done, n});
        settle();
        if (finish()) return false;
    }
    return true;
}

static bool get(const Buffer *b, void *data, size_t len) {
    if (len > b->size) len = b->size;
    if (!len) return true;
    if (b->quick) { memcpy(data, b->map, len); return true; }
    if (!stage.id && !make(&stage, STAGE_SIZE, STAGE)) return false;
    for (size_t done = 0, n; done < len; done += n) {
        n = len - done < STAGE_SIZE ? len - done : STAGE_SIZE;
        start();
        vkCmdCopyBuffer(cb, b->id, stage.id, 1, &(VkBufferCopy){done, 0, n});
        settle();
        if (finish()) return false;
        memcpy((uint8_t *)data + done, stage.map, n);
    }
    return true;
}

static bool blank(Buffer *b) {
    if (b->quick) { memset(b->map, 0, b->size); return true; }
    start();
    vkCmdFillBuffer(cb, b->id, 0, VK_WHOLE_SIZE, 0);
    settle();
    return finish() == VK_SUCCESS;
}

static VkPipeline pipe_for(int which) {
    uint32_t with = which <= SOLID ? mix : 0;
    VkPipeline *p = &pipes[with][which];
    if (*p) return *p;
    VkBool32 yes[3] = {(with & WITH_PAINT) != 0, (with & WITH_LAYERS) != 0, (with & ONE_BY_ONE) != 0};
    VkSpecializationInfo choice = {3, (VkSpecializationMapEntry[]){{0, 0, sizeof *yes}, {1, sizeof *yes, sizeof *yes}, {2, 2 * sizeof *yes, sizeof *yes}}, sizeof yes, yes};
    VkComputePipelineCreateInfo c = {.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, .layout = layout, .stage = {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
        .stage = VK_SHADER_STAGE_COMPUTE_BIT, .module = module, .pName = names[which], .pSpecializationInfo = &choice}};
    VkResult r = vkCreateComputePipelines(device, VK_NULL_HANDLE, 1, &c, NULL, p);
    if (r) { note(r); *p = VK_NULL_HANDLE; }
    return *p;
}

typedef struct { const Buffer *b; size_t at; } View;

// Groups of this size that it takes to cover so many pixels.
static uint32_t groups(uint32_t pixels, uint32_t size) { return (pixels + size - 1) / size; }

// Gets ready for a kernel or a drawing. `b[i]` goes to binding `i + 1`.
static bool bind(VkPipelineBindPoint point, VkPipeline p, const void *params, size_t len, int n, const View *b) {
    if (!p || trouble) return false;
    if (jobs == JOBS) {
        VkResult r = finish();
        start();
        note(r);
        if (trouble) return false;
    }
    memcpy(uniforms.map + jobs * JOB_SIZE, params, len);
    VkDescriptorSet set;
    VkResult r = vkAllocateDescriptorSets(device, &(VkDescriptorSetAllocateInfo){.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorPool = sets, .descriptorSetCount = 1, .pSetLayouts = &set_layout}, &set);
    if (r) { note(r); return false; }
    VkDescriptorBufferInfo info[BINDINGS] = {{uniforms.id, jobs * JOB_SIZE, len}};
    VkWriteDescriptorSet w[BINDINGS];
    for (int i = 0; i <= n; i++) {
        if (i) info[i] = (VkDescriptorBufferInfo){b[i - 1].b->id, b[i - 1].at, VK_WHOLE_SIZE};
        w[i] = (VkWriteDescriptorSet){.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, .dstSet = set, .dstBinding = i, .descriptorCount = 1,
            .descriptorType = i ? VK_DESCRIPTOR_TYPE_STORAGE_BUFFER : VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, .pBufferInfo = &info[i]};
    }
    vkUpdateDescriptorSets(device, n + 1, w, 0, NULL);
    vkCmdBindPipeline(cb, point, p);
    vkCmdBindDescriptorSets(cb, point, layout, 0, 1, &set, 0, NULL);
    jobs++;
    return true;
}
// Records a kernel. It does as many groups as it says here, or as `list` does.
static void encode_any(int which, const void *params, size_t len, int n, const View *b, uint32_t groups_x, uint32_t groups_y, const View *list) {
    if (!bind(VK_PIPELINE_BIND_POINT_COMPUTE, pipe_for(which), params, len, n, b)) return;
    if (list) vkCmdDispatchIndirect(cb, list->b->id, list->at);
    else vkCmdDispatch(cb, groups_x, groups_y, 1);
    settle();
}
static void encode(int which, const void *params, size_t len, int n, const View *b, uint32_t groups_x, uint32_t groups_y) { encode_any(which, params, len, n, b, groups_x, groups_y, NULL); }
static void encode_list(int which, const void *params, size_t len, int n, const View *b, View list) { encode_any(which, params, len, n, b, 0, 0, &list); }

// ---- The device

static int32_t give_up(uint8_t *err, size_t cap, const char *what) {
    if (instance) vkDestroyInstance(instance, NULL);
    instance = VK_NULL_HANDLE;
    return fail(err, cap, what);
}

// The queue that can compute, and draw too if there is one, or -1 for a device that can't run the kernels.
static int queue_of(VkPhysicalDevice d, bool *also_draws) {
    VkPhysicalDeviceProperties p;
    vkGetPhysicalDeviceProperties(d, &p);
    if (p.apiVersion < VK_API_VERSION_1_2 || p.limits.maxPerStageDescriptorStorageBuffers < BINDINGS - 1) return -1;
    VkPhysicalDeviceVulkan12Features more = {.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES};
    VkPhysicalDeviceFeatures2 f = {.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, .pNext = &more};
    vkGetPhysicalDeviceFeatures2(d, &f);
    if (!more.scalarBlockLayout) return -1;
    VkQueueFamilyProperties q[16];
    uint32_t n = 16;
    vkGetPhysicalDeviceQueueFamilyProperties(d, &n, q);
    *also_draws = true;
    for (uint32_t i = 0; i < n; i++) if (q[i].queueFlags & VK_QUEUE_COMPUTE_BIT && q[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) return (int)i;
    *also_draws = false;
    for (uint32_t i = 0; i < n; i++) if (q[i].queueFlags & VK_QUEUE_COMPUTE_BIT) return (int)i;
    return -1;
}

static bool has_extension(VkPhysicalDevice d, const char *name) {
    VkExtensionProperties e[512];
    uint32_t n = 512;
    vkEnumerateDeviceExtensionProperties(d, NULL, &n, e);
    for (uint32_t i = 0; i < n; i++) if (!strcmp(e[i].extensionName, name)) return true;
    return false;
}

void kiln_gpu_ready(void) {}
int32_t kiln_gpu_open(uint8_t *err, size_t cap) {
    if (device) return 0;
    const char *none = "no Vulkan here: install libvulkan1 and the driver of the graphics card (mesa-vulkan-drivers for AMD and Intel)";
#ifdef __APPLE__
    void *lib = dlopen("libvulkan.1.dylib", RTLD_NOW | RTLD_LOCAL);
#else
    void *lib = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
#endif
    if (!lib) return fail(err, cap, none);
    PFN_vkGetInstanceProcAddr find = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr");
    PFN_vkCreateInstance create = find ? (PFN_vkCreateInstance)find(NULL, "vkCreateInstance") : NULL;
    if (!create) return fail(err, cap, none);
    VkApplicationInfo app = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .pApplicationName = "kiln", .apiVersion = VK_API_VERSION_1_2};
    VkInstanceCreateInfo ci = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app};
#ifdef __APPLE__
    // Vulkan on a Mac runs on top of Metal, and has to be asked for by name. Only for testing this file.
    ci.flags = VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR;
    ci.enabledExtensionCount = 1;
    ci.ppEnabledExtensionNames = (const char *[]){"VK_KHR_portability_enumeration"};
#endif
    if (create(&ci, NULL, &instance)) { instance = VK_NULL_HANDLE; return fail(err, cap, none); }
#define X(name) name = (PFN_##name)find(instance, #name);
    FUNCTIONS(X)
#undef X
    VkPhysicalDevice all[16];
    uint32_t n = 16;
    if (vkEnumeratePhysicalDevices(instance, &n, all) < 0) n = 0;
    // The fastest kind wins. `KILN_GPU` picks one by a part of its name.
    static const int order[] = {[VK_PHYSICAL_DEVICE_TYPE_OTHER] = 1, [VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU] = 4, [VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU] = 5, [VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU] = 3, [VK_PHYSICAL_DEVICE_TYPE_CPU] = 2};
    const char *wish = getenv("KILN_GPU");
    char list[512] = "";
    int best = 0, family = -1;
    for (uint32_t i = 0; i < n; i++) {
        VkPhysicalDeviceProperties p;
        vkGetPhysicalDeviceProperties(all[i], &p);
        bool also;
        int q = queue_of(all[i], &also), rank = p.deviceType <= VK_PHYSICAL_DEVICE_TYPE_CPU ? order[p.deviceType] : 1;
        if (q < 0) continue;
        size_t used = strlen(list);
        snprintf(list + used, sizeof list - used, "%s\"%s\"", used ? ", " : "", p.deviceName);
        if (wish && *wish && !strstr(p.deviceName, wish)) continue;
        if (rank > best) { best = rank; gpu = all[i]; family = q; draws = also; about = p; }
    }
    if (family < 0) {
        char s[640];
        snprintf(s, sizeof s, "KILN_GPU is \"%s\", but there is only %s", wish ? wish : "", list);
        return give_up(err, cap, *list ? s : n ? "the graphics card or its driver is too old: Kiln needs Vulkan 1.2 with scalarBlockLayout" : none);
    }
    vkGetPhysicalDeviceMemoryProperties(gpu, &kinds);
    // With 800,000 easy ones, a laptop's Intel chip took a third longer than with rays. Apple's still broke even.
    if (about.deviceType != VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU) most_drawable = (size_t)1 << 18;

    float one = 1;
    VkDeviceQueueCreateInfo qi = {.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = (uint32_t)family, .queueCount = 1, .pQueuePriorities = &one};
    VkPhysicalDeviceVulkan12Features more = {.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, .scalarBlockLayout = VK_TRUE};
    // Devices that have this extension want it turned on.
    const char *subset = "VK_KHR_portability_subset";
    VkDeviceCreateInfo di = {.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .pNext = &more, .queueCreateInfoCount = 1, .pQueueCreateInfos = &qi, .enabledExtensionCount = has_extension(gpu, subset), .ppEnabledExtensionNames = &subset};
    VkResult r = vkCreateDevice(gpu, &di, NULL, &device);
    if (r) { device = VK_NULL_HANDLE; failed(err, cap, r); return -1; }
    vkGetDeviceQueue(device, (uint32_t)family, 0, &queue);

    VkDescriptorSetLayoutBinding b[BINDINGS];
    for (uint32_t i = 0; i < BINDINGS; i++) b[i] = (VkDescriptorSetLayoutBinding){i, i ? VK_DESCRIPTOR_TYPE_STORAGE_BUFFER : VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT | (i <= INSTANCES + 1 ? VK_SHADER_STAGE_VERTEX_BIT : 0), NULL};
    VkDescriptorPoolSize sizes[] = {{VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, JOBS}, {VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, JOBS * (BINDINGS - 1)}};
    note(vkCreateDescriptorSetLayout(device, &(VkDescriptorSetLayoutCreateInfo){.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, .bindingCount = BINDINGS, .pBindings = b}, NULL, &set_layout));
    note(vkCreatePipelineLayout(device, &(VkPipelineLayoutCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, .setLayoutCount = 1, .pSetLayouts = &set_layout}, NULL, &layout));
    note(vkCreateDescriptorPool(device, &(VkDescriptorPoolCreateInfo){.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, .maxSets = JOBS, .poolSizeCount = 2, .pPoolSizes = sizes}, NULL, &sets));
    note(vkCreateCommandPool(device, &(VkCommandPoolCreateInfo){.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .flags = VK_COMMAND_POOL_CREATE_TRANSIENT_BIT, .queueFamilyIndex = (uint32_t)family}, NULL, &pool));
    if (!trouble) note(vkAllocateCommandBuffers(device, &(VkCommandBufferAllocateInfo){.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = pool, .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1}, &cb));
    note(vkCreateFence(device, &(VkFenceCreateInfo){.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO}, NULL, &fence));
    note(vkCreateShaderModule(device, &(VkShaderModuleCreateInfo){.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = (size_t)((const char *)kiln_spv_end - (const char *)kiln_spv), .pCode = kiln_spv}, NULL, &module));
    if (!trouble && !make(&uniforms, JOBS * JOB_SIZE, STAGE)) note(VK_ERROR_OUT_OF_DEVICE_MEMORY);
    r = trouble;
    trouble = VK_SUCCESS;
    return r ? failed(err, cap, r) : 0;
}

void kiln_gpu_name(uint8_t *out, size_t cap) { fail(out, cap, about.deviceName); }

void kiln_gpu_driver(uint8_t *out, size_t cap) {
    VkPhysicalDeviceDriverProperties d = {.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES};
    vkGetPhysicalDeviceProperties2(gpu, &(VkPhysicalDeviceProperties2){.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, .pNext = &d});
    char s[640];
    snprintf(s, sizeof s, "Vulkan %u.%u, %s %s", VK_API_VERSION_MAJOR(about.apiVersion), VK_API_VERSION_MINOR(about.apiVersion), d.driverName, d.driverInfo);
    fail(out, cap, s);
}

uint32_t kiln_gpu_traits(void) {
    bool processor = about.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU;
    return (processor ? PROCESSOR : 0) | (processor || about.deviceType == VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU ? SHARED_MEMORY : 0)
        | (!processor && has_extension(gpu, "VK_KHR_ray_query") ? RAY_HARDWARE : 0);
}

int32_t kiln_gpu_needs(uint32_t what) { mix = mix_for(what); return 0; }

uint32_t kiln_gpu_shortcuts(void) {
    // A processor draws no faster than it finds what rays hit, and would do both.
    // Intel's chips work on few pixels in step, so they gain little by it, and simple scenes got an eighth slower.
    uint32_t all = SLIM_KERNELS | (about.vendorID == 0x8086 ? 0 : FIRST_HITS) | (draws && about.deviceType != VK_PHYSICAL_DEVICE_TYPE_CPU ? TRIANGLES : 0) | (*oidn_path ? OIDN : 0);
    for (uint32_t i = 0; i < kinds.memoryTypeCount; i++) if (local_and_open(i) && !is_window(i)) return all | DIRECT_MEMORY;
    return all;
}

// Nothing here steadies films, so `denoise` does each frame by itself.
int32_t kiln_gpu_follow(const void *params, const void *was, size_t was_len, const void *list, size_t n, uint8_t *err, size_t cap) { return 1; }
int32_t kiln_gpu_steady(float gain, uint8_t *err, size_t cap) { return fail(err, cap, "this device can't steady films"); }

// Buffers belong to one kind of memory, so all of them go.
uint32_t kiln_gpu_one_tree(void) { return 0; }
void kiln_gpu_use(uint32_t which) {
    if ((which ^ shortcuts) & DIRECT_MEMORY) {
        Buffer *all[] = {&film, &rays, &guides[0], &guides[1], &scratch[0], &scratch[1], &scratch[2], &pixels, &slots, &units, &counts, &cover, &lines, &dabs, &few, &bits, &masks, &drawing, &past[0], &past[1], &eye, &stood, &bore, &chosen, &moved, &seen[0], &seen[1]};
        known_seen = &scene[NODES];
        forget_drawn();
        for (int i = 0; i < SCENE; i++) drop(&scene[i]);
        for (size_t i = 0; i < sizeof all / sizeof *all; i++) drop(all[i]);
        for (int i = 0; i < FILM; i++) drop(&other.all[i]);
        other.w = other.h = 0;
        clean = NULL;
        counted = false;
    }
    shortcuts = which;
}

// ---- The scene

static int32_t send(int slot, size_t at, const void *data, size_t len) {
    Buffer *b = &scene[slot];
    if (!b->id || b->size < at + len) {
        // A scene without lights still needs something bound.
        Buffer more = {0};
        if (!make(&more, at + len + (at + len) / 4 + 256, SENT) && !make(&more, at + len, SENT)) return -1;
        size_t keep = at < b->size ? at : b->size;
        if (keep) {
            start();
            vkCmdCopyBuffer(cb, b->id, more.id, 1, &(VkBufferCopy){0, 0, keep});
            settle();
            if (finish()) { drop(&more); return -1; }
        }
        drop(b);
        *b = more;
    }
    if (slot == TRIS && len) rebent = true;
    if (slot == TRIS || slot == INSTANCES) forget_drawn();
    return put(b, at, data, len) ? 0 : -1;
}

// ---- What the camera sees

static void drop_image(Image *i) {
    if (i->view) vkDestroyImageView(device, i->view, NULL);
    if (i->id) vkDestroyImage(device, i->id, NULL);
    if (i->memory) vkFreeMemory(device, i->memory, NULL);
    *i = (Image){0};
}
static void drop_canvas(void) {
    if (canvas) vkDestroyFramebuffer(device, canvas, NULL);
    canvas = VK_NULL_HANDLE;
    canvas_width = canvas_height = 0;
    drop_image(&what);
    drop_image(&depth);
    for (int i = 0; i < VIEWS; i++) drop(&seen[i]);
    known_seen = &scene[NODES];
    forget_drawn();
}

static bool make_image(Image *i, uint32_t w, uint32_t h, VkFormat format, VkImageUsageFlags usage, VkImageAspectFlags aspect) {
    if (vkCreateImage(device, &(VkImageCreateInfo){.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .imageType = VK_IMAGE_TYPE_2D, .format = format, .extent = {w, h, 1}, .mipLevels = 1, .arrayLayers = 1,
        .samples = VK_SAMPLE_COUNT_1_BIT, .tiling = VK_IMAGE_TILING_OPTIMAL, .usage = usage}, NULL, &i->id)) { i->id = VK_NULL_HANDLE; return false; }
    VkMemoryRequirements need;
    vkGetImageMemoryRequirements(device, i->id, &need);
    int best = 0;
    uint32_t type = 0;
    for (uint32_t k = 0; k < kinds.memoryTypeCount; k++) if (need.memoryTypeBits >> k & 1 && suits(k, PRIVATE) > best) { best = suits(k, PRIVATE); type = k; }
    if (!best || vkAllocateMemory(device, &(VkMemoryAllocateInfo){.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = need.size, .memoryTypeIndex = type}, NULL, &i->memory)) { i->memory = VK_NULL_HANDLE; return false; }
    if (vkBindImageMemory(device, i->id, i->memory, 0)) return false;
    return !vkCreateImageView(device, &(VkImageViewCreateInfo){.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = i->id, .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = format, .subresourceRange = {aspect, 0, 1, 0, 1}}, NULL, &i->view);
}

static bool make_drawer(void) {
    if (drawer) return true;
    VkAttachmentDescription on[] = {
        {.format = VK_FORMAT_R32G32_UINT, .samples = VK_SAMPLE_COUNT_1_BIT, .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_STORE, .stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE, .stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE,
            .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED, .finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL},
        {.format = VK_FORMAT_D32_SFLOAT, .samples = VK_SAMPLE_COUNT_1_BIT, .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_DONT_CARE, .stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE, .stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE,
            .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED, .finalLayout = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL}};
    VkAttachmentReference color = {0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL}, z = {1, VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL};
    VkSubpassDescription sub = {.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS, .colorAttachmentCount = 1, .pColorAttachments = &color, .pDepthStencilAttachment = &z};
    // It sees all that was written before, and the copy that follows sees it.
    VkPipelineStageFlags drawing_ = VK_PIPELINE_STAGE_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    VkSubpassDependency order[] = {
        {VK_SUBPASS_EXTERNAL, 0, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, drawing_, VK_ACCESS_MEMORY_WRITE_BIT,
            VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT, 0},
        {0, VK_SUBPASS_EXTERNAL, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT, 0}};
    if (!pass && vkCreateRenderPass(device, &(VkRenderPassCreateInfo){.sType = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, .attachmentCount = 2, .pAttachments = on, .subpassCount = 1, .pSubpasses = &sub, .dependencyCount = 2, .pDependencies = order}, NULL, &pass)) {
        pass = VK_NULL_HANDLE;
        return false;
    }
    VkPipelineShaderStageCreateInfo stages[] = {
        {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_VERTEX_BIT, .module = module, .pName = "cornerMain"},
        {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_FRAGMENT_BIT, .module = module, .pName = "seenMain"}};
    VkPipelineColorBlendAttachmentState plain = {.colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT};
    VkGraphicsPipelineCreateInfo c = {.sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, .stageCount = 2, .pStages = stages, .layout = layout, .renderPass = pass,
        .pVertexInputState = &(VkPipelineVertexInputStateCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO},
        .pInputAssemblyState = &(VkPipelineInputAssemblyStateCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST},
        .pViewportState = &(VkPipelineViewportStateCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, .viewportCount = 1, .scissorCount = 1},
        .pRasterizationState = &(VkPipelineRasterizationStateCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, .lineWidth = 1},
        .pMultisampleState = &(VkPipelineMultisampleStateCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = VK_SAMPLE_COUNT_1_BIT},
        .pDepthStencilState = &(VkPipelineDepthStencilStateCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO, .depthTestEnable = VK_TRUE, .depthWriteEnable = VK_TRUE, .depthCompareOp = VK_COMPARE_OP_GREATER},
        .pColorBlendState = &(VkPipelineColorBlendStateCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, .attachmentCount = 1, .pAttachments = &plain},
        .pDynamicState = &(VkPipelineDynamicStateCreateInfo){.sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, .dynamicStateCount = 2, .pDynamicStates = (VkDynamicState[]){VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR}}};
    if (vkCreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &c, NULL, &drawer)) drawer = VK_NULL_HANDLE;
    return drawer;
}

static bool have_canvas(uint32_t w, uint32_t h) {
    if (canvas && canvas_width == w && canvas_height == h) return true;
    if (canvas) vkDestroyFramebuffer(device, canvas, NULL);
    canvas = VK_NULL_HANDLE;
    drop_image(&what);
    drop_image(&depth);
    canvas_width = w;
    canvas_height = h;
    if (!make_image(&what, w, h, VK_FORMAT_R32G32_UINT, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT, VK_IMAGE_ASPECT_COLOR_BIT)
        || !make_image(&depth, w, h, VK_FORMAT_D32_SFLOAT, VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT, VK_IMAGE_ASPECT_DEPTH_BIT)) return false;
    if (vkCreateFramebuffer(device, &(VkFramebufferCreateInfo){.sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, .renderPass = pass, .attachmentCount = 2, .pAttachments = (VkImageView[]){what.view, depth.view}, .width = w, .height = h, .layers = 1}, NULL, &canvas)) canvas = VK_NULL_HANDLE;
    return canvas;
}

// Has the first `places` of `PLACE` drawn for this camera, if that can be, and says so in `p`. The next kernels get it.
// Comes after `start`, and before anything else is recorded, as it may have to make things.
static void see(int view, uint32_t *p, int places) {
    p[DRAWN] = 0;
    known_seen = &scene[NODES];
    if (!draws || !can_draw(p)) return;
    uint32_t w = p[WIDTH], h = p[HEIGHT];
    if (!is_drawn(view, p, places)) {
        size_t layer = (size_t)w * h * 8;
        drawn[view].places = 0;
        if (w > about.limits.maxFramebufferWidth || h > about.limits.maxFramebufferHeight || !make_drawer() || !have_canvas(w, h)) return;
        if (seen[view].size < layer * places && !make(&seen[view], layer * places, PRIVATE)) return;
        uint32_t own[Params_SIZE / 4];
        memcpy(own, p, sizeof own);
        for (int k = 0; k < places; k++) {
            own[BATCH] = k;
            if (!bind(VK_PIPELINE_BIND_POINT_GRAPHICS, drawer, own, sizeof own, INSTANCES + 1, (const View[]){{&scene[NODES]}, {&scene[TRIS]}, {&scene[NORMALS]}, {&scene[INSTANCES]}})) return;
            vkCmdSetViewport(cb, 0, 1, &(VkViewport){0, 0, w, h, 0, 1});
            vkCmdSetScissor(cb, 0, 1, &(VkRect2D){{0, 0}, {w, h}});
            VkClearValue empty[] = {{.color.uint32 = {0xffffffffu, 0xffffffffu, 0, 0}}, {.depthStencil = {0, 0}}};
            vkCmdBeginRenderPass(cb, &(VkRenderPassBeginInfo){.sType = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, .renderPass = pass, .framebuffer = canvas, .renderArea = {{0, 0}, {w, h}}, .clearValueCount = 2, .pClearValues = empty}, VK_SUBPASS_CONTENTS_INLINE);
            for (size_t i = 0, n; i < instances; i += n) {
                n = alike(i);
                if (runs[i * 2 + 1]) vkCmdDraw(cb, runs[i * 2 + 1] * 3, (uint32_t)n, runs[i * 2] * 3, (uint32_t)i);
            }
            vkCmdEndRenderPass(cb);
            vkCmdCopyImageToBuffer(cb, what.id, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, seen[view].id, 1, &(VkBufferImageCopy){.bufferOffset = k * layer, .imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, .imageExtent = {w, h, 1}});
            settle();
        }
        memcpy(drawn[view].p, p, sizeof own);
        drawn[view].places = places;
    }
    p[DRAWN] = places;
    known_seen = &seen[view];
}

// ---- Pictures

static void trade(void) {
    Buffer *mine[FILM] = ITS_FILM;
    for (int i = 0; i < FILM; i++) { Buffer b = *mine[i]; *mine[i] = other.all[i]; other.all[i] = b; }
    uint32_t w = film_width, h = film_height;
    film_width = other.w; film_height = other.h;
    other.w = w; other.h = h;
}

// Has a film of this size, whatever is on it.
static bool have_film(uint32_t width, uint32_t height) {
    clean = NULL;
    counted = false;
    if (film.id && film_width == width && film_height == height) return true;
    Buffer *mine[FILM] = ITS_FILM;
    for (int i = 0; i < FILM; i++) drop(mine[i]);
    film_width = width;
    film_height = height;
    return make(&film, (size_t)width * height * 16, READ);
}

int32_t kiln_gpu_begin(uint32_t width, uint32_t height) {
    if ((film_width != width || film_height != height) && other.w == width && other.h == height) trade();
    if (!have_film(width, height)) return -1;
    // Whoever makes the film this small doesn't need it any more.
    if (width * height <= 64) { for (int i = 0; i < FILM; i++) drop(&other.all[i]); other.w = other.h = 0; drop(&bore); drop(&chosen); drop(&moved); drop_canvas(); oidn_forget(); }
    sharp = false;
    bool ok = blank(&film);
    for (int i = 0; i < 2; i++) if (guides[i].id) ok = ok && blank(&guides[i]);
    if (cover.id) ok = ok && blank(&cover);
    return ok ? 0 : -1;
}

// Everything a kernel that traces gets after its parameters: the scene, with three more buffers in between.
#define BOUND 15
#define THE_SCENE(...) {&scene[0]}, {&scene[1]}, {&scene[2]}, {&scene[3]}, {&scene[4]}, {&scene[5]}, __VA_ARGS__, {&scene[6]}, {&scene[7]}, {&scene[8]}, {&scene[9]}, {&scene[10]}, {known_seen}
#define ITS_SCENE(...) {THE_SCENE(__VA_ARGS__)}

// Runs a kernel that traces the scene, for as many rows.
static int32_t run(int which, const void *params, uint32_t rows, const Buffer *out, uint8_t *err, size_t cap) {
    const uint32_t *size = params;
    const View b[BOUND] = ITS_SCENE({out}, {out}, {out});
    start();
    encode(which, params, Params_SIZE, BOUND, b, groups(size[WIDTH], RAYS_WIDE), groups(rows, TALL));
    VkResult r = finish();
    return r ? failed(err, cap, r) : 0;
}

// Traces units and adds them to the film. `traced` receives how many rays each took.
int32_t kiln_gpu_samples(const void *params, const void *list, size_t n, uint32_t *traced, size_t traced_len, uint8_t *err, size_t cap) {
    uint32_t p[Params_SIZE / 4];
    memcpy(p, params, sizeof p);
    bool guided = p[GUIDES], ok = true;
    for (int i = 0; i < 2 && guided; i++) if (!guides[i].id) ok = ok && make(&guides[i], (size_t)film_width * film_height * 16, PRIVATE) && blank(&guides[i]);
    if (ok && p[CLEAR] && !cover.id) ok = make(&cover, (size_t)film_width * film_height * 4, READ) && blank(&cover);
    if (ok && !slots.id) ok = make(&slots, UNITS * SLOT_SIZE, PRIVATE);
    if (ok && units.size < n * Unit_SIZE) ok = make(&units, n * Unit_SIZE, SENT) && make(&rays, n * 8, READ);
    if (!ok) return fail(err, cap, "out of GPU memory");
    if (!put(&units, 0, list, n * Unit_SIZE) || !blank(&rays)) return fail(err, cap, "the GPU stopped");
    start();
    for (size_t at = 0; at < n; at += UNITS) {
        uint32_t many = p[BATCH] = (uint32_t)(n - at < UNITS ? n - at : UNITS);
        const View b[BOUND] = ITS_SCENE({&slots}, {&rays, at * 8}, {&units, at * Unit_SIZE});
        encode(INTEGRATE, p, sizeof p, BOUND, b, many, 1);
        encode(GATHER, p, sizeof p, 6, (const View[]){{&slots}, {&units, at * Unit_SIZE}, {&film}, {guides[0].id ? &guides[0] : &film}, {guides[1].id ? &guides[1] : &film}, {cover.id ? &cover : &film}}, many, 1);
    }
    VkResult r = finish();
    if (r) return failed(err, cap, r);
    return get(&rays, traced, (n * 2 < traced_len ? n * 2 : traced_len) * 4) ? 0 : fail(err, cap, "the GPU stopped");
}

// Says how many samples each tile has. Comes before `denoise` and `develop`.
int32_t kiln_gpu_count(const uint32_t *list, size_t n) {
    clean = NULL;
    if (counts.size < n * 4 && !make(&counts, n * 4, SENT)) return -1;
    counted = put(&counts, 0, list, n * 4);
    return counted ? 0 : -1;
}

// Draws: colours in steps onto the film unless the light is real, and lines beside it. `how` is a `Drawing`.
int32_t kiln_gpu_draw(const void *params, const void *how, uint32_t hard, uint8_t *err, size_t cap) {
    Drawing d;
    memcpy(&d, how, sizeof d);
    // These come without a `begin`, see `metal.m`.
    if (d.shading == 2 && !(d.line > 0) && !(d.inner > 0) && !hard && kiln_gpu_begin(d.w, d.h)) return fail(err, cap, "out of GPU memory");
    size_t pixel = (size_t)film_width * film_height * 4;
    if ((!cover.id && !make(&cover, pixel, READ)) || (!lines.id && !make(&lines, pixel, READ)) || (!drawing.id && !make(&drawing, sizeof d, SENT))) return fail(err, cap, "out of GPU memory");
    for (uint32_t top = 0; top < d.h; top += d.rows) {
        next_band(&d, top);
        size_t cells = (size_t)d.w * d.traced * Dab_SIZE, all = cells * d.side * d.side;
        size_t each = (size_t)d.w * d.traced * 4, blocks = (size_t)((d.w + 7) / 8) * ((d.traced + 7) / 8) * 4;
        size_t all_masks = (size_t)((d.w + 31) / 32 + 3) * 4 * 2 * d.traced;
        Buffer *from = hard ? &few : &dabs;
        if ((dabs.size < all && !make(&dabs, all, PRIVATE)) || (hard && few.size < cells && !make(&few, cells, PRIVATE)) || (bits.size < each + blocks && !make(&bits, each + blocks, PRIVATE)) || (masks.size < all_masks && !make(&masks, all_masks, PRIVATE))) return fail(err, cap, "out of GPU memory");
        if (!put(&drawing, 0, &d, sizeof d)) return fail(err, cap, "the GPU stopped");
        uint32_t p[Params_SIZE / 4];
        memcpy(p, params, sizeof p);
        start();
        if (d.side == 1) see(FOR_PICTURE, p, 1);
        const View b[BOUND] = ITS_SCENE({&dabs}, {&drawing}, {&dabs});
        encode(DRAW, p, sizeof p, BOUND, b, groups(d.w * d.side, RAYS_WIDE), groups(d.traced * d.side, TALL));
        if (hard) encode(VOTE, &d, sizeof d, 2, (const View[]){{&dabs}, {&few}}, groups(d.w, BLUR_WIDE), groups(d.traced, TALL));
        uint32_t side = d.side;
        if (hard) d.side = 1;
        vkCmdFillBuffer(cb, bits.id, each, blocks, 0);
        vkCmdFillBuffer(cb, masks.id, 0, all_masks, 0);
        settle();
        encode(EDGES, &d, sizeof d, 3, (const View[]){{from}, {&bits}, {&masks}}, groups(d.w, BLUR_WIDE), groups(d.traced, TALL));
        encode(INK, &d, sizeof d, 6, (const View[]){{from}, {&bits}, {&film}, {&cover}, {&lines}, {&masks}}, groups(d.w, BLUR_WIDE), groups(d.rows, TALL));
        d.side = side;
        VkResult r = finish();
        if (r) return failed(err, cap, r);
    }
    return 0;
}

int32_t kiln_gpu_solid(const void *params, uint8_t *err, size_t cap) { return run(SOLID, params, film_height, &film, err, cap); }

// Unlike Metal, we have to copy the picture to whichever device it finds before it can start.
void kiln_gpu_warm(uint32_t how, uint32_t samples) {}
void kiln_gpu_cool(void) {}
// One buffer of each is all it has.
void kiln_gpu_start_over(void) {}

// It takes the fastest device that it knows, which may be the processor.
static Oidn oidn_new_device(void) { return oidn.NewDevice(0); }

// Lets it smooth what is in the first buffers. They go there and back through here, as it may work on another device.
static bool hand_over(uint32_t w, uint32_t h, uint32_t how) {
    size_t len = (size_t)w * h * 16;
    if (sieve.w != w || sieve.h != h || sieve.how != how) {
        oidn_forget();
        Oidn b[3];
        for (int i = 0; i < 3; i++) b[i] = oidn.NewBuffer(oidn_device, len);
        if (!oidn_ready(b, w, h, how)) return false;
    }
    void *own = malloc(len);
    bool ok = own;
    for (int i = 0; ok && i < 3; i++) if ((ok = get(&scratch[i], own, len))) oidn.WriteBuffer(sieve.buffers[i], 0, len, own);
    if ((ok = ok && oidn_run())) oidn.ReadBuffer(sieve.buffers[0], 0, len, own);
    ok = ok && put(&scratch[0], 0, own, len);
    free(own);
    return ok;
}

int32_t kiln_gpu_denoise(uint32_t how, uint8_t *err, size_t cap) {
    for (int i = 0; i < 3; i++) if (!scratch[i].id && !make(&scratch[i], (size_t)film_width * film_height * 16, i < 2 ? READ : PRIVATE)) return fail(err, cap, "out of GPU memory");
    if (!guides[1].id || !counted) return fail(err, cap, "nothing to smooth");
    Clean c = {film_width, film_height, (film_width + 7) / 8, 1};
    uint32_t x = groups(c.w, BLUR_WIDE), y = groups(c.h, TALL);
    Buffer *a = &scratch[0], *b = &scratch[1], *shape = &scratch[2];
    if (how != OWN_WAY && shortcuts & OIDN && oidn_open()) {
        start();
        encode(HAND_OUT, &c, sizeof c, 7, (const View[]){{&film}, {&guides[0]}, {&guides[1]}, {&counts}, {a}, {b}, {shape}}, x, y);
        VkResult r = finish();
        if (r) return failed(err, cap, r);
        if (hand_over(c.w, c.h, how)) {
            clean = a;
            return 1;
        }
    }
    start();
    encode(CLEAN_START, &c, sizeof c, 6, (const View[]){{&film}, {&guides[0]}, {&guides[1]}, {a}, {shape}, {&counts}}, x, y);
    encode(CLEAN_SPIKES, &c, sizeof c, 4, (const View[]){{a}, {shape}, {b}, {&counts}}, x, y);
    for (int i = 0; i < 5; i++, c.step *= 2) {
        encode(CLEAN_BLUR, &c, sizeof c, 4, (const View[]){{b}, {shape}, {a}, {&counts}}, x, y);
        Buffer *t = a; a = b; b = t;
    }
    encode(CLEAN_END, &c, sizeof c, 4, (const View[]){{b}, {&guides[0]}, {a}, {&counts}}, x, y);
    VkResult r = finish();
    if (r) return failed(err, cap, r);
    clean = a;
    return 0;
}

// Finds how the light has changed since the picture before, and smooths it.
int32_t kiln_gpu_recall(const void *params, const void *was, size_t was_len, const void *list, size_t n, uint8_t *err, size_t cap) {
    // Things move now, so it will be a while until that is needed again.
    oidn_forget();
    uint32_t none[Params_SIZE / 4] = {0}, p[Params_SIZE / 4];
    memcpy(p, params, sizeof p);
    p[MOVED] = n > 0;
    if (p[BOUNCES] > MOST_BOUNCES) p[BOUNCES] = MOST_BOUNCES;
    const uint32_t *size = was_len && past[0].id ? was : none;
    if (past[0].size < (size_t)size[WIDTH] * size[HEIGHT] * 64) size = none;
    size_t all = (size_t)film_width * film_height * 64;
    Buffer *tris = &scene[TRIS];
    // Nobody knows what they were if nobody asked.
    if ((!n && rebent) || bore.size != tris->size) drop(&bore);
    bool known = bore.id;
    bool ok = (past[1].size >= all || make(&past[1], all, PRIVATE)) && (eye.id || make(&eye, Params_SIZE, SENT)) && (stood.size >= n * PLACING || make(&stood, n * PLACING + 256, SENT)) && (!n || known || make(&bore, tris->size, PRIVATE));
    // Shine has a picture of its own, below the other one.
    for (int i = 0; i < 3; i++) {
        size_t room = (size_t)film_width * film_height * (i < 2 ? 32 : 16);
        ok = ok && (scratch[i].size >= room || make(&scratch[i], room, i < 2 ? READ : PRIVATE));
    }
    size_t many = (size_t)film_width * film_height;
    for (int i = 0; i < 2; i++) ok = ok && (guides[i].id || make(&guides[i], many * 16, PRIVATE));
    ok = ok && (chosen.size >= (many + LIST) * 4 || make(&chosen, (many + LIST) * 4, PRIVATE)) && (moved.size >= many * 16 || make(&moved, many * 16, PRIVATE));
    // The larger film has room for paths that aren't done yet, as it isn't in use until `sharpen`.
    Buffer *later = &other.all[ROOM];
    ok = ok && (later->size >= many * 144 || make(later, many * 144, PRIVATE));
    if (!ok) return fail(err, cap, "out of GPU memory");
    if (!put(&eye, 0, size, Params_SIZE) || !put(&stood, 0, list, n * PLACING)) return fail(err, cap, "the GPU stopped");
    Clean c = {film_width, film_height, 0, 1};
    uint32_t x = groups(c.w, BLUR_WIDE), y = groups(c.h, TALL), both = groups(c.h * 2, TALL);
    Buffer *a = &scratch[0], *b = &scratch[1], *shape = &scratch[2], *old = past[0].id ? &past[0] : &past[1];
    start();
    see(FOR_LIGHT, p, 1);
    if (n) {
        const View its[BOUND] = ITS_SCENE({&moved}, {&stood}, {known ? &bore : tris});
        encode(TRACK, p, sizeof p, BOUND, its, groups(c.w, RAYS_WIDE), y);
        if (!known || rebent) {
            vkCmdCopyBuffer(cb, tris->id, bore.id, 1, &(VkBufferCopy){0, 0, tris->size});
            settle();
        }
    }
    rebent = false;
    vkCmdFillBuffer(cb, chosen.id, 0, LIST * 4, 0);
    settle();
    vkCmdFillBuffer(cb, chosen.id, 4, 8, 1);
    settle();
    const View some[BOUND + 4] = {THE_SCENE({&film}, {&guides[0]}, {&guides[1]}), {old}, {&eye}, {&moved}, {&chosen}}, found[BOUND + 1] = {THE_SCENE({later}, {&guides[0]}, {&guides[1]}), {&chosen}}, last[BOUND + 1] = {THE_SCENE({&film}, {later}, {later}), {&chosen}};
    encode(CHOOSE, p, sizeof p, BOUND + 4, some, groups(c.w, RAYS_WIDE), y);
    encode_list(QUICK, p, sizeof p, BOUND + 1, found, (View){&chosen});
    const View meeting[BOUND] = ITS_SCENE({later}, {&chosen}, {&chosen});
    for (uint32_t i = 1; i == 1 || i < p[BOUNCES]; i++) {
        if (i > 1) encode_list(ANSWER, p, sizeof p, BOUND, meeting, (View){&chosen});
        encode_list(MEET, p, sizeof p, BOUND, meeting, (View){&chosen});
        encode_list(ONWARD, p, sizeof p, BOUND + 1, found, (View){&chosen});
    }
    encode_list(GLOW, p, sizeof p, BOUND, meeting, (View){&chosen});
    encode_list(REACH, p, sizeof p, BOUND + 1, last, (View){&chosen});
    encode(SOFT_START, &c, sizeof c, 5, (const View[]){{&film}, {&guides[0]}, {&guides[1]}, {a}, {shape}}, x, y);
    encode(RECALL, p, sizeof p, 7, (const View[]){{a}, {shape}, {old}, {&past[1]}, {&eye}, {&moved}, {b}}, x, both);
    // Without any picture before it, there is more to smooth.
    for (int i = 0; i < (size[WIDTH] ? 4 : 5); i++, c.step *= 2) {
        encode(SOFT_BLUR, &c, sizeof c, 3, (const View[]){{b}, {shape}, {a}}, x, both);
        Buffer *t = a; a = b; b = t;
    }
    VkResult r = finish();
    if (r) return failed(err, cap, r);
    clean = b;
    if (!p[MEMORY]) return 0;
    Buffer t = past[0];
    past[0] = past[1];
    past[1] = t;
    return 0;
}

static void empty_list(const Buffer *list, size_t from) {
    settle();
    vkCmdFillBuffer(cb, list->id, from, LIST * 4, 0);
    settle();
    vkCmdFillBuffer(cb, list->id, from + 4, 8, 1);
    settle();
}

int32_t kiln_gpu_sharpen(const void *params, uint8_t *err, size_t cap) {
    uint32_t p[Params_SIZE / 4];
    memcpy(p, params, sizeof p);
    if (!clean) return fail(err, cap, "there is no light to put on it");
    // The other film has it after this.
    bool first = clean == &scratch[0];
    const Buffer *light = &other.all[first ? 3 : 4], *shape = &other.all[5];
    p[ACROSS] = film_width;
    p[BATCH] = film_height;
    trade();
    if (!have_film(p[WIDTH], p[HEIGHT])) return fail(err, cap, "out of GPU memory");
    for (int i = 0; i < 3; i++) if (!scratch[i].id && !make(&scratch[i], (size_t)film_width * film_height * 16, i < 2 ? READ : PRIVATE)) return fail(err, cap, "out of GPU memory");
    // Lines need this later, and until then it has room for trimmed edges.
    if (dabs.size < (size_t)film_width * film_height * 16 && !make(&dabs, (size_t)film_width * film_height * 16, PRIVATE)) return fail(err, cap, "out of GPU memory");
    float sun;
    memcpy(&sun, p + SUN_PICK, sizeof sun);
    little = &other.all[first ? 4 : 3];
    sharp = true;
    const Buffer *spots = &scratch[0], *sunny = &scratch[1], *list = &scratch[2];
    uint32_t w = p[WIDTH], h = p[HEIGHT], x = groups(w, RAYS_WIDE), y = groups(h, TALL);
    start();
    see(FOR_PICTURE, p, 4);
    const View b[BOUND + 2] = {THE_SCENE({&film}, {shape}, {light}), {spots}, {sunny}};
    encode(SHARPEN, p, sizeof p, BOUND + 2, b, x, y);
    const View second = {list, (LIST + (size_t)w * h) * 4}, third = {list, 2 * second.at + (size_t)w * h * 4};
    if (sun > 0) {
        const View looks[BOUND + 1] = {THE_SCENE({&film}, {spots}, {sunny}), {list}};
        empty_list(list, 0);
        encode(GLIMPSE, p, sizeof p, BOUND, looks, groups((w + 1) / 2, RAYS_WIDE), groups((h + 1) / 2, TALL));
        encode(GUESS, p, sizeof p, 4, (const View[]){{&film}, {spots}, {sunny}, {list}}, groups(w, BLUR_WIDE), y);
        encode_list(PEEK, p, sizeof p, BOUND + 1, looks, (View){list});
        empty_list(list, second.at);
    }
    empty_list(list, 0);
    empty_list(list, third.at);
    encode(CORNERS, p, sizeof p, 3, (const View[]){{spots}, {sunny}, {list}}, groups(w, BLUR_WIDE), y);
    const View edge[BOUND + 2] = {THE_SCENE({&film}, {spots}, {sunny}), {list}, {&dabs}};
    const View hard[BOUND + 3] = {THE_SCENE({shape}, {light}, {spots}), {sunny}, {list}, {&dabs}};
    encode_list(TRIM, p, sizeof p, BOUND + 2, edge, (View){list});
    encode_list(MEND, p, sizeof p, BOUND + 3, hard, third);
    encode_list(PASTE, p, sizeof p, 3, (const View[]){{&film}, {list}, {&dabs}}, (View){list});
    if (sun > 0) {
        encode_list(SHADE, p, sizeof p, BOUND, (const View[])ITS_SCENE({spots}, {sunny}, {list}), second);
        encode_list(EVEN, p, sizeof p, 4, (const View[]){{spots}, {sunny}, {list}, {list}}, second);
        encode_list(SHINE, p, sizeof p, 4, (const View[]){{&film}, {spots}, {sunny}, {list}}, second);
    }
    Clean c = {w, h, p[ACROSS], (int32_t)p[BATCH]};
    encode(SHRINK, &c, sizeof c, 2, (const View[]){{&film}, {little}}, groups(c.across, BLUR_WIDE), groups(p[BATCH], TALL));
    VkResult r = finish();
    return r ? failed(err, cap, r) : 0;
}

// `glow` is only for Macs so far.
int32_t kiln_gpu_develop(float gain, uint32_t how, float glow, uint8_t *out, size_t len, uint8_t *err, size_t cap) {
    if (!pixels.id && !make(&pixels, (size_t)film_width * film_height * 4, READ)) return fail(err, cap, "out of GPU memory");
    Developer d = {film_width, film_height, (film_width + 7) / 8, gain, how | (sharp ? COVER_ON_FILM : 0), counted && !clean, counted, 0};
    (void)glow;
    start();
    encode(DEVELOP, &d, sizeof d, 5, (const View[]){{clean ? clean : &film}, {&pixels}, {counted ? &counts : &film}, {cover.id ? &cover : &film}, {lines.id ? &lines : &film}}, groups(d.w, BLUR_WIDE), groups(d.h, TALL));
    VkResult r = finish();
    if (r) return failed(err, cap, r);
    return get(&pixels, out, len) ? 0 : fail(err, cap, "the GPU stopped");
}

void kiln_gpu_film(float *out, size_t len) { get(clean ? clean : sharp ? little : &film, out, len * 4); }

// Where light comes from: a `Glint` for every bit of it. As many paths as `params` says, one for each `Pick`.
int32_t kiln_gpu_account(const void *params, const void *list, size_t n, void *out, size_t count, uint8_t *err, size_t cap) {
    const uint32_t *p = params;
    if (p[BATCH] > n || (size_t)p[BATCH] * p[ACROSS] > count) return fail(err, cap, "no room for the answer");
    Buffer to = {0}, from = {0};
    int32_t r = 0;
    if (!make(&to, count * Glint_SIZE, READ) || !make(&from, n * Pick_SIZE, SENT)) r = fail(err, cap, "out of GPU memory");
    if (!r && !put(&from, 0, list, n * Pick_SIZE)) r = fail(err, cap, "the GPU stopped");
    if (!r) {
        const View b[BOUND] = ITS_SCENE({&to}, {&from}, {&from});
        start();
        encode(ACCOUNT, params, Params_SIZE, BOUND, b, groups(ACCOUNT_WIDE, RAYS_WIDE), groups((p[BATCH] + ACCOUNT_WIDE - 1) / ACCOUNT_WIDE, TALL));
        VkResult went = finish();
        if (went) r = failed(err, cap, went);
    }
    if (!r && !get(&to, out, count * Glint_SIZE)) r = fail(err, cap, "the GPU stopped");
    drop(&to);
    drop(&from);
    return r;
}

// What the centre of every pixel sees, as a `First` each. Goes in bands, as some
// drivers allow 128 MB in a buffer at most.
// Only Metal starts on it before anybody needs it.
void kiln_gpu_ask(const void *params) { (void)params; }

int32_t kiln_gpu_first_hit(const void *params, void *out, size_t count, uint8_t *err, size_t cap) {
    uint32_t p[Params_SIZE / 4];
    memcpy(p, params, sizeof p);
    size_t row = (size_t)p[WIDTH] * First_SIZE, height = p[HEIGHT], rows = STAGE_SIZE / row / TALL * TALL;
    if (rows < TALL) rows = TALL;
    if (rows > height) rows = height;
    if (count < p[WIDTH] * height) return fail(err, cap, "no room for the answer");
    Buffer b = {0};
    if (!make(&b, rows * row, READ)) return fail(err, cap, "out of GPU memory");
    int32_t r = 0;
    for (size_t at = 0; at < height && !r; at += rows) {
        size_t n = height - at < rows ? height - at : rows;
        p[BATCH] = (uint32_t)at;
        r = run(FIRST_HIT, p, (uint32_t)n, &b, err, cap);
        if (!r && !get(&b, (uint8_t *)out + at * row, n * row)) r = fail(err, cap, "the GPU stopped");
    }
    drop(&b);
    return r;
}

int32_t kiln_gpu_play(const uint8_t *name, size_t name_len, double moment, uint64_t first, uint32_t w, uint32_t h, uint32_t anew, uint8_t *err, size_t cap) {
    return fail(err, cap, "videos inside of a scene need a Mac for now");
}

// Pictures without rays, and those that are handed over before they are done, which `Stage.take_all` asks no one but a Mac for.
int32_t kiln_gpu_surround(uint8_t *err, size_t cap) { return fail(err, cap, "--fast needs a Mac for now; take --quick or --draft"); }
int32_t kiln_gpu_light(const void *params, const void *bulbs, size_t n, uint8_t *err, size_t cap) { return kiln_gpu_surround(err, cap); }
int32_t kiln_gpu_develop_soon(float gain, uint32_t how, const void *small_one, uint8_t *err, size_t cap) { return fail(err, cap, "this needs a Mac for now"); }
int32_t kiln_gpu_meet(uint32_t k, void *first, size_t count, uint8_t *err, size_t cap) { return fail(err, cap, "no such picture"); }
int32_t kiln_gpu_collect(uint32_t k, uint8_t *out, size_t len, void *first, size_t count, uint8_t *err, size_t cap) { return fail(err, cap, "no such picture"); }
void kiln_gpu_press(uint32_t k, const uint8_t *stamp, size_t len, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t across, float much) {}
