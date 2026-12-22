#include "text_cache.hpp"

#include <cstdlib>
#include <iostream>
#include <memory>

int main() {
    hymission::TextCache<std::shared_ptr<int>> cache;
    int renders = 0;
    // 10 px per byte, truncated to the limit like an ellipsized title.
    const auto get = [&](const std::string& text, int limit, double red = 1.0) {
        return *cache.get(text, red, 1.0, 1.0, 16, limit,
            [&](int max) { ++renders; const int full = static_cast<int>(text.size()) * 10; return std::make_shared<int>(max > 0 && full > max ? max : full); },
            [](const auto& texture) { return *texture; });
    };
    bool ok = get("title", 100) == 50 && renders == 1;
    ok &= get("title", 80) == 50 && get("title", 50) == 50 && renders == 1; // still fits: same texture
    ok &= get("title", 40) == 40 && renders == 2;                           // truncated for this width
    ok &= get("title", 40) == 40 && renders == 2;
    ok &= get("title", 100, 0.5) == 50 && renders == 3;                     // another color
    ok &= get(std::string(500, 'x'), 100) == 100 && renders == 4;           // never rendered unlimited
    cache.clear();
    ok &= get("title", 100) == 50 && renders == 5;
    for (int i = 0; i < 1000; ++i)
        ok &= get(std::to_string(i), 100) > 0; // stays bounded and valid across eviction
    if (!ok)
        std::cerr << "FAIL: text cache\n";
    return ok ? EXIT_SUCCESS : EXIT_FAILURE;
}
