
function setup_audio(filename, pattern)

    if nargin < 2
        pattern = 'single';
    end

    %% Audio simulation configuration

    fs = 48000;
    Ts = 1/fs;
    duration = 4;

    %% Locate MEM file

    root = fileparts(fileparts(mfilename('fullpath')));

    filename = char(filename);

    if ~endsWith(filename, '.mem')
        filename = [filename '.mem'];
    end

    mem = fullfile(root, 'data', 'mem', filename);

    assert(isfile(mem), ...
        'MEM file not found: %s', mem);

    %% Read packed coefficients

    lines = strip(readlines(mem));
    lines(lines == "") = [];
    lines = lines(:);

    assert(~isempty(lines), 'MEM file is empty.');

    assert(all(strlength(lines) == 14), ...
        'Invalid coefficient word length.');

    % Split hexadecimal words to preserve integer precision
    hi = uint64(hex2dec(extractBetween(lines, 1, 7)));
    lo = uint64(hex2dec(extractBetween(lines, 8, 14)));

    words = bitor(bitshift(hi, 28), lo);

    %% Unpack 18-bit coefficients

    mask = uint64(2^18 - 1);

    coeffs = double([
        bitand(bitshift(words, -36), mask), ...
        bitand(bitshift(words, -18), mask), ...
        bitand(words, mask)
    ]);

    %% Decode signed fixed-point values

    negative = coeffs >= 2^17;
    coeffs(negative) = coeffs(negative) - 2^18;

    coeffs = coeffs / 2^16;

    %% Create coefficient vectors

    num_modes = size(coeffs, 1);

    c1 = coeffs(:, 1).';
    c2 = coeffs(:, 2).';
    g  = coeffs(:, 3).';

    %% Check resonator stability

    assert(all(abs(c2) < 1 & ...
        1 - c1 - c2 > 0 & ...
        1 + c1 - c2 > 0), ...
        'Unstable or marginally stable coefficients.');

    %% Generate collision impulse

    N = round(duration * fs);
    t = (0:N-1)' * Ts;

    x = zeros(N, 1);

    % Collision events: [time (s), 8-bit magnitude]
    switch lower(pattern)
        case 'single'
            collisions = [
                0.0, 255
            ];
        case 'bounce'
            e = 0.75;
            num_bounces = 12;
            magnitude = 255;
            interval = 0.6;
            time = 0.1;
            collisions = zeros(num_bounces, 2);
            for i = 1:num_bounces
                collisions(i, :) = [time, round(magnitude)];
                time = time + interval;
                interval = interval * e;
                magnitude = magnitude * e;
            end
        case 'particles'
            num_collisions = 100;
            times = sort(rand(num_collisions, 1) ...
                * (duration - 1));
            magnitudes = 255 * rand(num_collisions, 1).^2;
            magnitudes = magnitudes .* exp(-times / 1.5);
            collisions = [times, round(magnitudes)];
        otherwise
            error('Unknown collision pattern: %s', pattern);
    end


    for i = 1:size(collisions, 1)

        idx = round(collisions(i, 1) * fs) + 1;

        assert(idx >= 1 && idx <= N, ...
            'Collision outside simulation duration.');

        x(idx) = min(255/256, ...
            x(idx) + collisions(i, 2)/256);

    end

    collision = timeseries(x, t);

    stop_time = t(end);

    %% Export variables to MATLAB base workspace

    assignin('base', 'fs', fs);
    assignin('base', 'Ts', Ts);
    assignin('base', 'duration', duration);
    assignin('base', 'num_modes', num_modes);

    assignin('base', 'c1', c1);
    assignin('base', 'c2', c2);
    assignin('base', 'g', g);

    assignin('base', 'x', x);
    assignin('base', 't', t);
    assignin('base', 'collision', collision);
    assignin('base', 'stop_time', stop_time);

    %% Display configuration

    fprintf('Loaded: %s\n', mem);
    fprintf('Sample rate: %d Hz\n', fs);
    fprintf('Number of modes: %d\n', num_modes);
    fprintf('Duration: %.2f s\n', duration);

    disp(table(c1.', c2.', g.', ...
        'VariableNames', {'c1', 'c2', 'g'}));

end