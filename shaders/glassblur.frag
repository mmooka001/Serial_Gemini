#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 sampleStep;
} ubuf;
layout(binding = 1) uniform sampler2D source;

vec4 blurPair(float distance)
{
    vec2 offset = distance * ubuf.sampleStep;
    return texture(source, qt_TexCoord0 + offset) + texture(source, qt_TexCoord0 - offset);
}

void main()
{
    vec4 blurred = texture(source, qt_TexCoord0) * 0.11283;
    blurred += blurPair(1.0) * 0.10856;
    blurred += blurPair(2.0) * 0.09670;
    blurred += blurPair(3.0) * 0.07973;
    blurred += blurPair(4.0) * 0.06086;
    blurred += blurPair(5.0) * 0.04301;
    blurred += blurPair(6.0) * 0.02813;
    blurred += blurPair(7.0) * 0.01704;
    blurred += blurPair(8.0) * 0.00955;
    fragColor = blurred * ubuf.qt_Opacity;
}
