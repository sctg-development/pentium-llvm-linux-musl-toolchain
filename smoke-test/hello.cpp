// C++ smoke test for the i586 (no SSE) toolchain bundle.
//
// Covers the pieces that need the libc++ / libc++abi / libunwind runtimes
// built by this repository: iostreams, exceptions (the unwinder), STL
// containers, threads, and 64-bit atomics (cmpxchg8b on i586). Exit code 0
// means every check passed.
#include <atomic>
#include <cstdint>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

// Throwing through several frames proves that libunwind finds the unwind
// tables emitted by clang for this target.
static int thrower(int depth) {
  if (depth == 0) throw std::runtime_error("unwound");
  return thrower(depth - 1) + 1;
}

int main() {
  bool ok = true;

  try {
    thrower(5);
    ok = false;
  } catch (const std::runtime_error& e) {
    ok = ok && std::string(e.what()) == "unwound";
  }

  std::map<std::string, int> counts;
  for (const char* word : {"a", "b", "a"}) counts[word]++;
  ok = ok && counts["a"] == 2 && counts["b"] == 1;

  std::atomic<std::uint64_t> total{0};
  std::vector<std::thread> workers;
  for (int i = 0; i < 4; ++i)
    workers.emplace_back([&total] {
      for (int n = 0; n < 10000; ++n) total.fetch_add(1);
    });
  for (auto& worker : workers) worker.join();
  ok = ok && total.load() == 40000;

  std::cout << (ok ? "smoke-cpp ok" : "smoke-cpp FAILED") << std::endl;
  return ok ? 0 : 1;
}
