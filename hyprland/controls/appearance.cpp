#include "appearance.hpp"

#include <csignal>
#include <fcntl.h>
#include <spawn.h>
#include <string>
#include <unistd.h>

#include <hyprland/src/Compositor.hpp>

extern char** environ;

static std::function<void(bool)> tell;
static std::string               rest;
static wl_event_source*          source = nullptr;
static int                       pipe_  = -1;
static pid_t                     child  = -1;

static void close_() {
    if (source)
        wl_event_source_remove(source);
    if (pipe_ >= 0)
        close(pipe_);
    source = nullptr, pipe_ = -1;
}

static int read_(int fd, uint32_t mask, void*) {
    char       text[512];
    const auto SIZE = read(fd, text, sizeof text);
    if (SIZE > 0)
        rest.append(text, SIZE);
    else if (SIZE == 0 || (errno != EAGAIN && errno != EINTR))
        close_();
    static bool reset = false;
    for (size_t end; (end = rest.find('\n')) != std::string::npos; rest.erase(0, end + 1)) {
        const auto LINE = rest.substr(0, end);
        // A key that was reset is named without a value under it.
        if (LINE.starts_with('/'))
            reset = true;
        else if (!LINE.empty() || reset) {
            reset = false;
            tell(!LINE.contains("prefer-dark"));
        }
    }
    return 0;
}

void Appearance::init(std::function<void(bool)> callback) {
    tell = std::move(callback);
    int ends[2];
    if (pipe2(ends, O_CLOEXEC) != 0)
        return;
    const char* KEY     = "/org/gnome/desktop/interface/color-scheme";
    const char* ARGS[]  = {SHELL, "-c", "value=$(" DCONF " read $0); echo \"${value:-unset}\"; exec " DCONF " watch $0", KEY, nullptr};
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, ends[1], STDOUT_FILENO);
    // Hyprland blocks SIGTERM and ignores SIGPIPE, which a child would inherit.
    posix_spawnattr_t attributes;
    sigset_t          none, pipe;
    sigemptyset(&none), sigemptyset(&pipe), sigaddset(&pipe, SIGPIPE);
    posix_spawnattr_init(&attributes);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
    posix_spawnattr_setsigmask(&attributes, &none);
    posix_spawnattr_setsigdefault(&attributes, &pipe);
    if (posix_spawn(&child, SHELL, &actions, &attributes, const_cast<char**>(ARGS), environ) != 0)
        child = -1;
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    close(ends[1]);
    pipe_ = ends[0];
    fcntl(pipe_, F_SETFL, O_NONBLOCK);
    source = wl_event_loop_add_fd(g_pCompositor->m_wlEventLoop, pipe_, WL_EVENT_READABLE, read_, nullptr);
}

void Appearance::exit() {
    // Hyprland has its children reaped by the kernel. After an end of file the
    // number may belong to somebody else.
    if (source && child > 0)
        kill(child, SIGTERM);
    close_();
    child = -1, rest.clear(), tell = nullptr;
}
