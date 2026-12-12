#pragma once
// C++17, macOS. One instance per worker. Call begin() just before work,
// rest() only after completion, and idle() as soon as the queue drains.
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fcntl.h>
#include <string>
#include <sys/file.h>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>

namespace gpucoord {
class Client {
    using Clock = std::chrono::steady_clock;
    std::string id, root;
    int fd = -1, cached = 100, tokens = 0;
    double debt = 0, refresh = 0, nextPulse = 0, nextPause = 0, rateStart = 0;
    static double wall() {
        return std::chrono::duration<double>(std::chrono::system_clock::now().time_since_epoch()).count();
    }
    static bool valid(const std::string& s) {
        return !s.empty() && s.size() <= 48 && s[0] >= 'a' && s[0] <= 'z' &&
            s.find_first_not_of("abcdefghijklmnopqrstuvwxyz0123456789-") == std::string::npos;
    }
    void emit(const char *prefix, double value) const {
        std::string dest = root + "/" + prefix + "-" + id;
        std::string temp = dest + ".XXXXXX";
        int f = mkstemp(temp.data());
        if (f < 0) return;
        char buf[96];
        auto n = snprintf(buf, sizeof buf, "%.6f %.3f\n", wall(), value);
        bool ok = n > 0 && size_t(n) < sizeof buf && write(f, buf, n) == n;
        close(f);
        if (!ok || rename(temp.c_str(), dest.c_str()) != 0) unlink(temp.c_str());
    }
    int readBudget() const {
        int f = open((root + "/state.json").c_str(), O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC);
        if (f < 0) return 100;
        char buf[32768];
        struct stat st {};
        auto n = !fstat(f, &st) && S_ISREG(st.st_mode) ? read(f, buf, sizeof buf) : -1;
        close(f);
        if (n <= 0 || size_t(n) >= sizeof buf || n != st.st_size) return 100;
        // Parse only the canonical, sorted, compact v1 wire format.
        std::string data(buf,n), tail = "\"version\":1}", key = "\"" + id + "\":";
        auto t = data.rfind(",\"timestamp\":");
        auto start = data.rfind("\"targets\":{");
        if (data[0] != '{' || data.size() < tail.size() ||
            data.compare(data.size()-tail.size(), tail.size(), tail) ||
            t == data.npos || start == data.npos || start >= t || data[t-1] != '}') return 100;
        char *end = nullptr;
        double age = wall() - strtod(data.c_str()+t+13, &end);
        if (!(age >= 0 && age <= 2) || *end != ',') return 100;
        auto k = data.find(key, start+11);
        if (k == data.npos || k >= t || (data[k-1] != '{' && data[k-1] != ',')) return 100;
        const char* num = data.c_str()+k+key.size();
        if (*num < '1' || *num > '9') return 100;
        long share = strtol(num, &end, 10);
        return (*end == ',' || *end == '}') && share >= 1 && share <= 100 ? int(share) : 100;
    }
public:
    static double now() { return std::chrono::duration<double>(Clock::now().time_since_epoch()).count(); }
    explicit Client(std::string name, std::string directory = "") : id(std::move(name)), root(std::move(directory)) {
        if (!valid(id)) { root.clear(); return; }
        if (root.empty()) {
            if (auto path = getenv("GPU_COORDINATOR_ROOT")) root = path;
            else if (auto home = getenv("HOME")) root = std::string(home) + "/Library/Application Support/GPU Coordinator";
        }
        if (root.empty() || root[0] != '/') root.clear();
    }
    Client(const Client&) = delete;
    Client& operator=(const Client&) = delete;
    ~Client() { idle(); }
    void begin() {
        if (root.empty() || fd >= 0) return;
        fd = open((root+"/client-"+id+".lock").c_str(), O_RDWR|O_CREAT|O_CLOEXEC|O_NONBLOCK|O_NOFOLLOW,0600);
        if (fd < 0 || flock(fd, LOCK_SH|LOCK_NB)) { idle(); return; }
        rateStart = now();
    }
    void idle() {
        if (fd >= 0) close(fd);
        fd = -1; tokens = 0; cached = 100; debt = refresh = rateStart = 0;
    }
    int budget() {
        if (root.empty()) return 100;
        if (now() >= refresh) {
            int share = readBudget();
            if (share != cached) debt = 0;
            cached = share;
            refresh = now()+0.05;
        }
        return cached;
    }
    void token() {
        if (fd < 0) return;
        ++tokens;
        auto delta = now() - rateStart;
        if (delta >= 0.5) { emit("rate", tokens/delta); tokens = 0; rateStart = now(); }
    }
    void reportStep(double seconds) {
        if (fd >= 0 && seconds > 0 && seconds <= 1e6) emit("step", seconds);
    }
    void rest(double seconds) {
        if (root.empty() || !(seconds > 0)) return;
        const int p = budget();
        if (p == 100) return;
        // Coalesce tiny rests. Carry measured timer overshoot into the next burst.
        debt = std::min(0.1, debt + seconds*(100-p)/p);
        if (debt < 0.002) return;
        while (debt > 0 && budget() == p) {
            const double start = now();
            std::this_thread::sleep_for(std::chrono::duration<double>(std::min(debt,0.02)));
            const double end = now();
            debt = std::max(-0.005, debt - (end-start));
            if (end >= nextPause) {
                nextPause = end + 0.5;
                emit("pause-gpu", (end-start)*1000);
            }
        }
    }
    // For backends without an explicit request lifetime. A pulse expires after 450 ms.
    double completed(double gpuSeconds) {
        if (!root.empty() && gpuSeconds > 0) {
            if (now() >= nextPulse) { emit("pulse", 1); nextPulse = now()+0.1; }
            rest(gpuSeconds);
        }
        return gpuSeconds;
    }
};
}
