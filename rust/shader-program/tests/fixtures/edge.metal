constant float ls_edge_g0 = 1e-05f;
constant float ls_edge_g1[2] = {2.0f, 3.25f};
static int ls_edge_f0(int v0, constant LoomUniforms &u, LoomShaderInputs inputs) {
    bool v1 = false;
    float v2[3] = {};
    v1 = true;
    v2[1] = 4.0f;
    v2[clamp(int(v0), 0, 2)] = 5.0f;
    if (v1) {
        return 0;
    }
    return ((-2147483647 - 1) / select(v0, int(1), v0 == int(0)));
    return int(0);
}
LOOM_FILL(edge) {
    float4 v0 = float4(0);
    float2x2 v1 = float2x2(0);
    int2 v2 = int2(0);
    v1 = float2x2(1.0f);
    v1[0].yx = float2(2.0f, 3.0f);
    v2 = (int2(1, 2) << (int2(3, 4) & int2(31)));
    v0.x = ((rsqrt(round(fmod((1.5f - 0.5f * floor(1.5f / 0.5f)), 0.25f))) * 57.29578f) * 0.017453292f);
    v0.y = float(ls_edge_f0((-2147483647 - 1), u, inputs));
    v0.z = dfdx(dfdy(u.scale));
    v0.w = float4(inputs.sample0(position, 1.0f)).x;
    return half4(v0);
    return half4(float4(0));
}
