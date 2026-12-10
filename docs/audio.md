## Audio Engine Documentation
Compiled materials for ease of viewing.  
The audio engine generates collision sounds procedurally to avoid memory costs of prerecorded audio samples.  
| Specification | Value |
|---|---:|
| System clock | 25 MHz |
| Sampling rate | ~48 kHz |
| PWM resolution | 8 bits |
| PWM frequency | ~97.66 kHz |
| Resonators per sound | 5 |
| Coefficient width | 18 bits |
| Resonator state width | 24 bits |
| Accumulator width | 44 bits |
## Top level module hierarchy
![alt text](topdiagram-updated.png)
## Resonator Simulink reference model
The circuit implements a damped harmonic oscillator in discrete time using a recurrence relation.  
$$
y[n] = c_1y[n-1] + c_2y[n-2] + gx[n-1]
$$  
![alt text](resonator_bank.png)
## Resonator module datapath
All computations are performed with fixed-point arithmetic.  

![alt text](lucidchart-datapath.png)
Diagrams made in Lucidchart and Simulink.