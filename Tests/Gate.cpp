#include "GPUCoordinator.hpp"
#include <cassert>
#include <iostream>
int main() {
  GPUCoordinatorGate gate;
  assert(!gate.defer(1000,true));
  gate.submitted(1000);
  gate.completed(1010);
  assert(gate.defer(1010,true));
  assert(gate.wake() && *gate.wake() == 1040);
  assert(!gate.defer(1040,true));
  gate.submitted(1040);
  gate.completed(1045);
  assert(!gate.defer(1045,false));
  assert(!gate.wake());
  std::cout << "PASS Splash gate at 25% and idle release\n";
}
