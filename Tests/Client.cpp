#include "GPUClient.hpp"
#include <cassert>
#include <cstdio>
#include <fstream>
#include <filesystem>
#include <iomanip>
int main() {
    char dir[] = "/tmp/gpucoord.XXXXXX";
    assert(mkdtemp(dir));
    gpucoord::Client client("demo",dir);
    client.begin();
    auto writeState = [&] (double age) {
        std::ofstream out(std::string(dir)+"/state.json");
        out << std::fixed << std::setprecision(6) << "{\"targets\":{\"demo\":50},\"timestamp\":"
            << std::chrono::duration<double>(std::chrono::system_clock::now().time_since_epoch()).count()-age
            << ",\"version\":1}";
    };
    writeState(0);
    assert(client.budget()==50);
    double start = client.now();
    client.rest(0.01);
    assert(client.now()-start >= 0.009);
    client.completed(.001);
    assert(std::filesystem::exists(std::string(dir)+"/pulse-demo"));
    writeState(3);
    usleep(60000);
    assert(client.budget()==100);
    client.idle();
    std::filesystem::remove_all(dir);
    puts("PASS C++17 burst, pulse and expiry");
}
