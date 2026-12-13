$ErrorActionPreference = 'Stop'
$nl = [Environment]::NewLine

function Replace-Checked {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$Old,
    [Parameter(Mandatory = $true)][string]$New,
    [int]$ExpectedCount = 1
  )
  $fullPath = Join-Path (Get-Location) $Path
  if (-not (Test-Path -LiteralPath $fullPath)) { throw "Source file not found: $Path" }
  $content = [IO.File]::ReadAllText($fullPath)
  $count = 0
  $offset = 0
  while ($true) {
    $index = $content.IndexOf($Old, $offset, [StringComparison]::Ordinal)
    if ($index -lt 0) { break }
    $count++
    $offset = $index + $Old.Length
  }
  if ($count -ne $ExpectedCount) { throw "Patch guard failed for $Path. Expected $ExpectedCount match(es), found $count. No replacement performed." }
  $content = $content.Replace($Old, $New)
  [IO.File]::WriteAllText($fullPath, $content, [Text.UTF8Encoding]::new($false))
  Write-Host "PATCHED $Path ($count replacement(s))"
}

# Header arguments: mutable local copies at the exact C1317 call sites.
$p = 'source/blender/draw/engines/eevee/shaders/eevee_deferred_combine.bsl.hh'
Replace-Checked -Path $p -Old '  const uint3 bin_indices = gbuf.header.bin_index_per_layer();' -New ('  const uint3 bin_indices = gbuf.header.bin_index_per_layer();' + $nl + '  gbuffer::Header mutable_header = gbuf.header;')
Replace-Checked -Path $p -Old 'reader.read_thickness(gbuf.header, texel)' -New 'reader.read_thickness(mutable_header, texel)'

$p = 'source/blender/draw/engines/eevee/shaders/eevee_deferred_eval.bsl.hh'
Replace-Checked -Path $p -Old '  const Thickness thickness = reader.read_thickness(gbuf.header, texel);' -New ('  gbuffer::Header mutable_header = gbuf.header;' + $nl + '  Thickness thickness = reader.read_thickness(mutable_header, texel);') -ExpectedCount 3
Replace-Checked -Path $p -Old '      ctx.stack.cl[i] = closure_light_new(util_tx, gbuf.layer[i], V);' -New ('      ClosureUndetermined closure_copy = gbuf.layer[i];' + $nl + '      ctx.stack.cl[i] = closure_light_new(util_tx, closure_copy, V);')
Replace-Checked -Path $p -Old '          float3 indirect_light = lightprobes.eval(samp, gbuf.layer[i], P, V, thickness);' -New ('          ClosureUndetermined closure_copy = gbuf.layer[i];' + $nl + '          float3 indirect_light = lightprobes.eval(samp, closure_copy, P, V, thickness);')

$p = 'source/blender/draw/engines/eevee/shaders/eevee_fast_gi.bsl.hh'
Replace-Checked -Path $p -Old '  const Thickness thickness = reader.read_thickness(gbuf.header, texel_fullres);' -New ('  gbuffer::Header mutable_header = gbuf.header;' + $nl + '  Thickness thickness = reader.read_thickness(mutable_header, texel_fullres);')
Replace-Checked -Path $p -Old '    return views.get(0).normal_view_to_world(normal.xyz * 2.0f - 1.0f);' -New ('    ViewMatrices view = views.view_buf[0];' + $nl + '    return view.normal_view_to_world(normal.xyz * 2.0f - 1.0f);')
Replace-Checked -Path $p -Old '    float3 sample_P = views.get(0).point_screen_to_world(float3(sample_uv, sample_depth));' -New ('    ViewMatrices view = views.view_buf[0];' + $nl + '    float3 sample_P = view.point_screen_to_world(float3(sample_uv, sample_depth));') -ExpectedCount 2

# Resource-wrapper receiver workarounds: use writable local SRT aliases, but keep
# the wrapper's bound GPU resources themselves unchanged and read-only.
$p = 'source/blender/draw/engines/eevee/shaders/eevee_ltc_lut_lib.bsl.hh'
Replace-Checked -Path $p -Old '  return util_tx.sample_lut(coords, UTIL_LTC_MAT_LAYER);' -New ('  [[resource_table]] UtilityTexture util_tx_mutable = util_tx;' + $nl + '  return util_tx_mutable.sample_lut(coords, UTIL_LTC_MAT_LAYER);')

$p = 'source/blender/draw/engines/eevee/shaders/eevee_bxdf_lut_lib.bsl.hh'
Replace-Checked -Path $p -Old '    const float4 data = util_tx.sample_lut(coords, UTIL_BRDF_LAYER);' -New ('    [[resource_table]] UtilityTexture util_tx_mutable = util_tx;' + $nl + '    const float4 data = util_tx_mutable.sample_lut(coords, UTIL_BRDF_LAYER);')
Replace-Checked -Path $p -Old '    const float4 data = util_tx.sample_bsdf_lut(coords.xy, coords.z);' -New ('    [[resource_table]] UtilityTexture util_tx_mutable = util_tx;' + $nl + '    const float4 data = util_tx_mutable.sample_bsdf_lut(coords.xy, coords.z);') -ExpectedCount 2

$p = 'source/blender/draw/engines/eevee/shaders/eevee_subsurface_lib.bsl.hh'
Replace-Checked -Path $p -Old '  return util_tx.sample_extend(float2(u, 0.0f), UTIL_SSS_TRANSMITTANCE_PROFILE_LAYER).r;' -New ('  [[resource_table]] UtilityTexture util_tx_mutable = util_tx;' + $nl + '  return util_tx_mutable.sample_extend(float2(u, 0.0f), UTIL_SSS_TRANSMITTANCE_PROFILE_LAYER).r;')

$p = 'source/blender/draw/engines/eevee/shaders/eevee_shadow_tracing.bsl.hh'
Replace-Checked -Path $p -Old '    const ViewMatrices view = views.get(0);' -New '    ViewMatrices view = views.view_buf[0];'
Replace-Checked -Path $p -Old '    [[resource_table]] const Sampling sampling = srd.sampling;' -New '    [[resource_table]] Sampling sampling = srd.sampling;'
Replace-Checked -Path $p -Old '    [[resource_table]] const UtilityTexture util_tx = srd.util_tx;' -New '    [[resource_table]] UtilityTexture util_tx = srd.util_tx;'

$p = 'source/blender/draw/engines/eevee/shaders/eevee_lightprobe_volume.bsl.hh'
$old = '    int index = -1;' + $nl + '    float random = square(pcg4d(float4(P, sampling.rng_1D_get(SAMPLING_LIGHTPROBE))).x) * 0.75f;'
$new = '    int index = -1;' + $nl + '    [[resource_table]] Sampling sampling_mutable = sampling;' + $nl + '    float random = square(pcg4d(float4(P, sampling_mutable.rng_1D_get(SAMPLING_LIGHTPROBE))).x) * 0.75f;'
Replace-Checked -Path $p -Old $old -New $new

$p = 'source/blender/draw/engines/eevee/shaders/eevee_lightprobe.bsl.hh'
Replace-Checked -Path $p -Old '    [[resource_table]] const Sampling samp = sampling;' -New '    [[resource_table]] Sampling samp = sampling;'

# Copy view matrices from the UBO array directly, avoiding the generated get() receiver.
$p = 'source/blender/draw/engines/eevee/shaders/eevee_velocity.bsl.hh'
Replace-Checked -Path $p -Old '    const ViewMatrices view = views.get(0);' -New '    ViewMatrices view = views.view_buf[0];'

$p = 'source/blender/draw/engines/eevee/shaders/eevee_depth_of_field_lib.bsl.hh'
Replace-Checked -Path $p -Old '  const ViewMatrices view = views.get(0);' -New '  ViewMatrices view = views.view_buf[0];'

# Reader receiver and read-only value parameter in spatial denoising.
$p = 'source/blender/draw/engines/eevee/shaders/eevee_ray_denoise.bsl.hh'
Replace-Checked -Path $p -Old '    float3 sample_N = reader.read_bin(sample_texel_fullres, closure_index).N;' -New ('    [[resource_table]] gbuffer::Reader reader_mutable = reader;' + $nl + '    float3 sample_N = reader_mutable.read_bin(sample_texel_fullres, closure_index).N;')
Replace-Checked -Path $p -Old '  ViewMatrices view,' -New '  const ViewMatrices view,'

# ViewMatrices is only read by these helper functions; qualify all by-value formals.
$p = 'source/blender/draw/engines/eevee/shaders/eevee_ray_trace_screen_lib.bsl.hh'
Replace-Checked -Path $p -Old 'ViewMatrices view,' -New 'const ViewMatrices view,' -ExpectedCount 6

$p = 'source/blender/draw/engines/eevee/shaders/eevee_ray_types_lib.bsl.hh'
Replace-Checked -Path $p -Old '  static ScreenSpaceRay create(ViewMatrices view, Ray ray, float2 pixel_size)' -New '  static ScreenSpaceRay create(const ViewMatrices view, Ray ray, float2 pixel_size)'

# Ray-tracing path: mutable local Header/Thickness for exact reported call sites.
$p = 'source/blender/draw/engines/eevee/shaders/eevee_ray_trace.bsl.hh'
Replace-Checked -Path $p -Old '  const Thickness thickness = reader.read_thickness(gbuf_header, texel_fullres);' -New '  Thickness thickness = reader.read_thickness(gbuf_header, texel_fullres);' -ExpectedCount 2
Replace-Checked -Path $p -Old '    const gbuffer::Header gbuf_header = reader.read_header(texel_fullres);' -New '    gbuffer::Header gbuf_header = reader.read_header(texel_fullres);'

Write-Host 'EEVEE NVIDIA C1317 source patch completed with all replacement guards satisfied.'
