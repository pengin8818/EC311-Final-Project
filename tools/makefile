CXX = g++
CXXFLAGS = -std=c++17 -O2 -Wall -Wextra

SRC = tools/generate_modal_coeffs.cpp

ifeq ($(OS),Windows_NT)
    TARGET = cgen.exe
else
    TARGET = cgen
endif

.PHONY: all

all: $(TARGET)

$(TARGET): $(SRC)
	$(CXX) $(CXXFLAGS) $(SRC) -o $(TARGET)