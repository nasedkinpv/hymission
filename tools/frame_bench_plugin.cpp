// Test-only plugin: per-frame CPU time and frame spacing of one output, read through
// `hyprctl frame-bench reset|report`. Loaded by tools/nested_check.sh, never by the host session.
#include <algorithm>
#include <chrono>
#include <format>
#include <vector>

#include <GLES3/gl32.h>

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

namespace {
using Clock = std::chrono::steady_clock;

// CPU time of the compositor thread: comparable between runs on a loaded machine.
// With `gpu-reset` a frame is measured in wall time up to glFinish() instead.
bool finish = false;
double busy() {
    timespec t{};
    clock_gettime(finish ? CLOCK_MONOTONIC : CLOCK_THREAD_CPUTIME_ID, &t);
    return static_cast<double>(t.tv_sec) * 1e3 + static_cast<double>(t.tv_nsec) / 1e6;
}

CHyprSignalListener listener;
SP<IPC::Socket1::SCommand> command;
Clock::time_point since = Clock::now(), last{};
double start = 0, beat = 0;
std::vector<double> cpu, gaps, stalls;
wl_event_source* heartbeat = nullptr;

double at(std::vector<double> v, double q) {
    if (v.empty())
        return 0;
    std::ranges::sort(v);
    return v[static_cast<std::size_t>(q * static_cast<double>(v.size() - 1))];
}

double ms(Clock::duration d) {
    return std::chrono::duration<double, std::milli>(d).count();
}

// Work done by the compositor thread between two ticks, inside or outside a frame.
int onHeartbeat(void*) {
    const double now = busy();
    if (beat > 0)
        stalls.push_back(now - beat);
    beat = now;
    wl_event_source_timer_update(heartbeat, 1);
    return 0;
}
} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    listener = Event::bus()->m_events.render.stage.listen([](Event::SRenderStageEvent event) {
        if (!event.monitor || !event.monitor->m_name.starts_with("HEADLESS"))
            return;
        const auto now = Clock::now();
        if (event.stage == RENDER_PRE) {
            if (last != Clock::time_point{})
                gaps.push_back(ms(now - last));
            last = now;
            start = busy();
        } else if (event.stage == RENDER_POST && start > 0) {
            if (finish)
                glFinish();
            cpu.push_back(busy() - start);
            start = 0;
        }
    });
    heartbeat = wl_event_loop_add_timer(g_pCompositor->m_wlEventLoop, onHeartbeat, nullptr);
    wl_event_source_timer_update(heartbeat, 1);
    command = HyprlandAPI::registerHyprCtlCommand(handle, IPC::Socket1::SCommand{
        .name = "frame-bench",
        .match = IPC::Socket1::COMMAND_MATCH_PREFIX,
        .handler = [](const IPC::Socket1::SRequest& request) -> IPC::Socket1::SResponse {
            if (request.command.ends_with("reset")) {
                cpu.clear();
                gaps.clear();
                stalls.clear();
                since = Clock::now();
                last = {};
                finish = request.command.contains("gpu");
                start = beat = 0;
                return "ok";
            }
            return std::format("frames/s {:6.1f} | frame ms p50 {:.2f} p95 {:.2f} max {:.2f} | gap p95 {:.1f} | thread work ms p99 {:.1f} max {:.1f}", cpu.size() * 1000.0 / ms(Clock::now() - since),
                               at(cpu, .5), at(cpu, .95), at(cpu, 1), at(gaps, .95), at(stalls, .99), at(stalls, 1));
        },
    });
    return {"frame-bench", "test-only frame timing", "hymission", "1"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    wl_event_source_remove(heartbeat);
    listener.reset();
}
