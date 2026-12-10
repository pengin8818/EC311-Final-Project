## How to use the audio tools in this project
The audio in this project uses a hex
file storing coefficients.
Included is a C++ program that simply computes
the coefficients from the sound parameters
formatted in a csv file. Find csv presets
in [data/presets](data/presets/).  
The tool below is only needed if you wanted to change the default sound. If you have the modal_coeffs.mem
file in Vivado you are good to go.

#### cgen - turn raw data into hex for Vivado
In [tools](../tools/):  
1. Run make to generate the cgen executable
2. cgen usage: ```./cgen <input> <output>```
    - input: Path to input CSV file
    - output: Path to destination MEM file  
    Arguments are optional and by default it
    will use mode_presets.csv as input and
    modal_coeffs.mem as output.  
    i.e. you may simply run ```./cgen```  

A .mem file is needed for both Vivado and MATLAB
In Vivado, import modal_coeffs.mem as a design source

NOTE: The csv file must have 5 rows of data as the
number of modes is hardcoded to 5

#### Using the MATLAB model
This is for using the Simulink reference model.  
In [prototypes](../prototypes/):  
1. Use setup_audio.m to generate values for Simulink  
    Type in Command Window: ```setup_audio <filename> <pattern>```  
    - filename should be the name of the .mem file
      excluding the .mem  
    - pattern is impulse pattern with options:  
        single  
        bounce  
        particles  
    Example: ```setup_audio woodblock bounce```  
    You should see values get generated in the Workspace.  
2. Press 'Run' in Simulink window  
    You should see 'out' added to the Workspace  
After this you can inspect the output in a few ways.  
- output sound: ```sound(out.audio, fs)```  
- click 'scope' block to view the waveform  
- save the sound file: ```audiowrite('filename.wav', out.audio, fs)```  
etc.  