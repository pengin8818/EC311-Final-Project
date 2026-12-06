CXX = g++
CXXFLAGS = -std=c++17 -Wall -Wextra -O2

SRC = generate_modal_coeffs.cpp
TARGET = cgen
CSV = ../data/mode_presets.csv
MEM = ../data/modal_coeffs.mem

.PHONY: all clean

all: $(MEM)

$(TARGET): $(SRC)
	$(CXX) $(CXXFLAGS) $< -o $@

# $(MEM): $(TARGET) $(CSV)
# 	./$(TARGET) $(CSV) $(MEM)

clean:
	rm -f $(TARGET)