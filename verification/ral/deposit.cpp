#include <svdpi.h>
#include <vpi_user.h>
#include <cstdint>

// Preserve the other half of a 64-bit address, including its X/Z bits.
extern "C" svBit rb_dma_deposit(const char *path, unsigned word_index, unsigned value) {
    vpiHandle obj = vpi_handle_by_name(const_cast<char *>(path), nullptr);
    if (!obj) {
        vpi_printf("DMA VPI signal not found: %s\n", path);
        return 0;
    }
    const int width = vpi_get(vpiSize, obj);
    if (width < 1 || width > 64 || word_index > 1 || (word_index && width != 64)) {
        vpi_release_handle(obj);
        return 0;
    }
    s_vpi_value v{};
    v.format = vpiVectorVal;
    vpi_get_value(obj, &v);
    s_vpi_vecval data[2]{v.value.vector[0], {}};
    if (width > 32) data[1] = v.value.vector[1];
    if (width < 32) value &= (uint32_t{1} << width) - 1;
    data[word_index].aval = value;
    data[word_index].bval = 0;
    v.value.vector = data;
    vpi_put_value(obj, &v, nullptr, vpiNoDelay);
    vpi_get_value(obj, &v);
    const auto written = v.value.vector[word_index];
    vpi_release_handle(obj);
    return !written.bval && static_cast<uint32_t>(written.aval) == value;
}
