#include <fstream>
#include <iostream>
#include <iomanip>
#include <sstream>

#include <string>
#include <vector>
#include <type_traits>

#include <cmath>
#include <cstdint> // specify bit width

// for math readability
using std::sin;
using std::cos;
using std::exp;
using std::round;
using std::ldexp;

constexpr double SAMPLE_RATE = 48000.0;
constexpr double PI = 3.14159265358979323846;
constexpr int COEFF_WIDTH = 18;
constexpr int FRAC_BITS = 16;
constexpr int COEFF_MIN = -(1 << (COEFF_WIDTH - 1));
constexpr int COEFF_MAX = (1 << (COEFF_WIDTH - 1)) - 1;
constexpr std::uint64_t COEFF_MASK = (1ULL << COEFF_WIDTH) - 1;
constexpr int WORD_WIDTH = COEFF_WIDTH * 3;
constexpr int HEX_WIDTH = (WORD_WIDTH + 3) / 4;

struct Mode {
    double freq;
    double tau;
    double amp;
    bool is_valid() const { return freq > 0 && tau > 0; }
};
struct Coeffs {
    double c1;
    double c2;
    double g;
};

template <typename T>
T read_field(std::istream &ss);
bool validate(const std::vector<Mode> &modes);
Coeffs generate_coeffs(const Mode &m, double fs = SAMPLE_RATE);
std::int32_t to_fixed_point(double val, int frac_bits = FRAC_BITS);
std::uint64_t pack_coeffs(const Coeffs& coeffs);
void write_coeffs(const Coeffs& coeffs, std::ostream& os);

int main(int argc, char *argv[]) {
    const std::string ifile_path = (argc > 1) ? argv[1] : "data/presets/mode_presets.csv";
    const std::string ofile_path = (argc > 2) ? argv[2] : "data/mem/modal_coeffs.mem";

    std::vector<Mode> modes;

    std::ifstream ifile(ifile_path);
    if (!ifile) {
        std::cerr << "Cannot open input file: " << ifile_path << '\n';
        return 1;
    }

    std::string line;
    std::getline(ifile, line); // consume header (todo: validate)
    while (std::getline(ifile, line)) { // read by line
        std::istringstream ss(line);
        Mode m{
            read_field<double>(ss),
            read_field<double>(ss),
            read_field<double>(ss)
        };
        modes.push_back(m);
    }
    // validate
    if (!validate(modes)) {
        // throw error
    }
    std::ofstream ofile(ofile_path);
    if (!ofile) {
        std::cerr << "Cannot open output file: " << ofile_path << '\n';
        return 1;
    }
    for (const Mode& m : modes) {
        write_coeffs(generate_coeffs(m), ofile);
    }

    return 0;
}
template <typename T>
T read_field(std::istream& ss) {
    std::string field;
    if (!std::getline(ss, field, ',')) {
        // throw error
    }
    std::size_t pos; // todo: validate lengths
    if constexpr (std::is_same_v<T, int>) {
        return std::stoi(field, &pos);
    } else if constexpr (std::is_same_v<T,double>) {
        return std::stod(field, &pos);
    }
}

bool validate(const std::vector<Mode> &modes) {
    if (modes.empty()) return false;
    for (const Mode& m : modes) {
        if (!m.is_valid()) {
            return false;
        }
        // todo: additional checks
    }
    return true;
}
Coeffs generate_coeffs(const Mode &m, double fs) {
    const double r = exp(-1.0 / (m.tau*fs));
    const double theta = (2.0*PI) * (m.freq/fs);
    const double c1 = 2*r*cos(theta);
    const double c2 = -(r*r);
    const double g = m.amp * r * sin(theta);

    return {c1, c2, g};
}
std::int32_t to_fixed_point(double val, int frac_bits) {
    // q=round(x*2^16)
    // x=q*2^(-16)
    // ldexp(x,n) = x*2^n
    // todo: validate arguments
    double x = round(ldexp(val, frac_bits));
    if (x < COEFF_MIN) { // saturated values
        x = COEFF_MIN;
    }
    if (x > COEFF_MAX) {
        x = COEFF_MAX;
    }
    return static_cast<std::int32_t>(x);
}
std::uint64_t pack_coeffs(const Coeffs& coeffs) {
    uint64_t c1 = COEFF_MASK & static_cast<std::uint64_t>(to_fixed_point(coeffs.c1, FRAC_BITS));
    uint64_t c2 = COEFF_MASK & static_cast<std::uint64_t>(to_fixed_point(coeffs.c2, FRAC_BITS));
    uint64_t g = COEFF_MASK & static_cast<std::uint64_t>(to_fixed_point(coeffs.g, FRAC_BITS));

    c1 = c1 << COEFF_WIDTH * 2;
    c2 = c2 << COEFF_WIDTH;
    // packed word layout (54 bits)
    // [53:36] c1
    // [35:18] c2
    // [17:0] g
    return c1 | c2 | g;
}
void write_coeffs(const Coeffs& coeffs, std::ostream& os) {
    const std::uint64_t word = pack_coeffs(coeffs);
    os << std::hex << std::setfill('0') << std::setw(HEX_WIDTH) << word << '\n';
}