#include "AdultForwardTarget.hpp"
#include <cassert>
#include <limits>

int main() {
    using namespace adult_forward;
    struct Owner { Address rig, transform; };
    Registry<Owner> table;
    Shifts a{}, b{};
    assert(table.empty());
    assert(offsets(38322,46844,a));
    assert(offsets(-8500,0,b));
    Shifts invalid{};
    assert(!offsets(0,0,invalid));
    assert(offsets(285633,-406441,invalid) && invalid[0] > .285f && invalid[1] < -.406f);
    assert(!table.insert({0,8},1,a) && !table.insert({1,8},0,a));
    assert(table.insert({1,10},123,a) && table.insert({2,20},234,b));
    assert(!table.insert({1,99},456,b));
    assert(table.find(1)->owner.transform == 10 && table.find(1)->shifts == a);
    assert(table.find(2)->owner.transform == 20 && table.find(2)->shifts == b && !table.find(3));
    assert(table.erase(1,123) && !table.find(1) && !table.empty());
    assert(table.insert({1,99},456,b) && !table.erase(1,123));
    assert(table.find(1)->owner.transform == 99 && table.find(1)->ticket == 456);
    assert(table.erase(2,234) && table.erase(1,456) && table.empty());

    const Target input{1.f,2.f,3.f,42.f};
    Target left = input, right = input;
    assert(shift_z(left,a[0]) && shift_z(right,a[1]));
    assert(left == (Target{1.f,2.f,3.f + a[0],42.f}));
    assert(right == (Target{1.f,2.f,3.f + a[1],42.f}));
    assert(!shift_z(right,0.f) && right[2] == 3.f + a[1]);
    assert(shift_z(right,b[0]) && right[2] < 3.f + a[1]);
    Target bad{std::numeric_limits<float>::quiet_NaN(),2.f,3.f,42.f};
    assert(!shift_z(bad,a[0]) && bad[2] == 3.f);
}
