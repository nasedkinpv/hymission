#pragma once
#include <cstddef>
#include <map>
#include <string>
#include <tuple>
#include <utility>

namespace hymission {

// Hyprland's renderText() lays out, rasterizes and uploads on every call. Overview text only
// changes with its content, size, color or width limit, so keep the textures while it is open.
// Fades belong in the draw alpha, not in the color given here.
template <class Texture>
class TextCache {
  public:
    // render(maxWidth) returns the texture (0 = unlimited); widthOf(texture) returns its width.
    template <class Render, class WidthOf>
    Texture get(const std::string& text, double r, double g, double b, int size, int maxWidth, Render&& render, WidthOf&& widthOf) {
        const auto cached = [&](int limit) -> Texture {
            const Key key{text, r, g, b, size, limit};
            if (const auto it = m_entries.find(key); it != m_entries.end())
                return it->second;
            if (m_entries.size() >= MAX_ENTRIES)
                m_entries.clear();
            return m_entries.emplace(key, render(limit)).first->second;
        };
        // A title that fits looks the same at any limit, so a preview changing size reuses one
        // texture. Very long titles are never drawn unlimited: they could exceed the texture size.
        if (maxWidth > 0 && text.size() <= MAX_UNLIMITED_BYTES) {
            auto full = cached(0);
            if (full && widthOf(full) <= maxWidth)
                return full;
        }
        return cached(maxWidth);
    }

    void clear() { m_entries.clear(); }

  private:
    using Key = std::tuple<std::string, double, double, double, int, int>;
    static constexpr std::size_t MAX_ENTRIES = 256;
    static constexpr std::size_t MAX_UNLIMITED_BYTES = 200;
    std::map<Key, Texture> m_entries;
};

} // namespace hymission
