// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#include <metal_stdlib>
using namespace metal;

// MARK: - The shared 2-D renderer (Graphics/MetalCanvas.swift)
//
// One render pass per view. Attachment 0 is the view's drawable; attachments 1 and 2 are
// memoryless (tile memory only, nothing written to RAM), four channels each, one per layer of a
// pack (Graphics/DrawList.swift). A fill layer's shapes add their exact pixel area to attachment 1
// (pieces that meet add up to full coverage, with no seam). A stroke layer's segments and corner
// pieces OR a 32-sample mask into attachment 2, so where segments overlap at a corner or cross
// they count once, as a path stroke does. `dbComposite` then turns both into coverage, lays the
// pack's four colours over each other in order, blends the result onto the drawable and clears
// both for the next pack. tools/metal/check.sh runs the same arithmetic on Linux (its emulator
// mirrors these functions line for line) against a reference rasteriser.

struct DBPrim {
    float4 box;
    float4 a;
    float4 b;
    float4 clip;
    uint kind;
    uint channel;
    uint pad0;
    uint pad1;
    float4 pad2;
};

struct DBFrame {
    float2 sizePx;     // drawable size in pixels
    float scale;       // pixels per point
    float pad;
};

struct DBPack {
    float4 colors[4];  // premultiplied
    float4 bounds;     // points
    uint count;
};

struct DBShapeIn {
    float4 position [[position]];
    uint prim [[flat]];
};

struct DBCoverage {
    float4 coverage [[color(1)]];
};

struct DBMasks {
    uint4 masks [[color(2)]];
};

struct DBCompositeOut {
    half4 color [[color(0)]];
    float4 coverage [[color(1)]];
    uint4 masks [[color(2)]];
};

static float4 dbCorner(float4 box, uint vid, constant DBFrame &frame) {
    float2 p = float2((vid & 1) ? box.z : box.x, (vid & 2) ? box.w : box.y) * frame.scale;
    return float4(p.x / frame.sizePx.x * 2.0 - 1.0, 1.0 - p.y / frame.sizePx.y * 2.0, 0.0, 1.0);
}

/// How much of [lo, hi] lies inside [a, b].
static float dbSpan(float lo, float hi, float a, float b) {
    return max(0.0, min(hi, b) - max(lo, a));
}

/// Pixel `c` (centre, pixels) covered by rectangle `r` (pixels).
static float dbRect(float2 c, float4 r) {
    return dbSpan(c.x - 0.5, c.x + 0.5, r.x, r.z) * dbSpan(c.y - 0.5, c.y + 0.5, r.y, r.w);
}

/// The integral over [xa, xb] of a straight line from ya to yb held inside [lo, hi].
static float dbClampedLine(float xa, float xb, float ya, float yb, float lo, float hi) {
    float w = xb - xa, d = yb - ya;
    if (w <= 0.0) return 0.0;
    if (abs(d) < 1e-6) return w * clamp(ya, lo, hi);
    float t0 = clamp((lo - ya) / d, 0.0, 1.0), t1 = clamp((hi - ya) / d, 0.0, 1.0);
    float ta = min(t0, t1), tb = max(t0, t1);
    // Before ta and after tb the line is past one bound; between them it is inside.
    float inside = (tb - ta) * (ya + d * (ta + tb) * 0.5);
    return w * (ta * clamp(ya, lo, hi) + inside + (1.0 - tb) * clamp(yb, lo, hi));
}

/// A band piece from xa to xb whose top and bottom edges run straight: the exact area of the
/// pixel between the two edges.
static float dbTrapezoid(float2 c, float4 a, float4 b) {
    float lo = max(c.x - 0.5, a.x), hi = min(c.x + 0.5, a.y);
    if (hi <= lo || a.y <= a.x) return 0.0;
    float t0 = (lo - a.x) / (a.y - a.x), t1 = (hi - a.x) / (a.y - a.x);
    float top0 = mix(a.z, a.w, t0), top1 = mix(a.z, a.w, t1);
    float bottom0 = mix(b.x, b.y, t0), bottom1 = mix(b.x, b.y, t1);
    float y0 = c.y - 0.5, y1 = c.y + 0.5;
    return abs(dbClampedLine(lo, hi, bottom0, bottom1, y0, y1) - dbClampedLine(lo, hi, top0, top1, y0, y1));
}

/// Sample `k` of 32 in a pixel (centre-relative): every row and every column of a 32 x 32 grid
/// holds exactly one, so near-level and near-upright edges both get 32 steps.
static float2 dbSample(uint k) {
    return float2((float(k) + 0.5) / 32.0 - 0.5, (float((k * 13u) & 31u) + 0.5) / 32.0 - 0.5);
}

/// Point `q` on a segment `hw` half-wide: round-ended (`round`) or cut square at its ends.
static bool dbInSegment(float2 q, float4 a, float hw, bool round) {
    float2 p0 = a.xy, d = a.zw - a.xy;
    float len = length(d);
    if (len <= 0.0) return false;
    float2 u = d / len;
    float along = dot(q - p0, u);
    if (round) return length(q - (p0 + u * clamp(along, 0.0, len))) <= hw;
    return along >= 0.0 && along <= len && abs(dot(q - p0, float2(-u.y, u.x))) <= hw;
}

/// Point `q` in a convex corner piece (four corners in order; a repeated corner makes a triangle).
static bool dbInQuad(float2 q, float4 a, float4 b) {
    float2 p[4] = { a.xy, a.zw, b.xy, b.zw };
    float side = 0.0;
    for (int i = 0; i < 4; i++) {
        float2 e = p[(i + 1) % 4] - p[i];
        if (length(e) <= 1e-6) continue;
        float cr = e.x * (q.y - p[i].y) - e.y * (q.x - p[i].x);
        if (cr == 0.0) continue;
        if (side == 0.0) side = cr; else if ((cr > 0.0) != (side > 0.0)) return false;
    }
    return side != 0.0;
}

/// An ellipse in rectangle `r`.
static float dbEllipse(float2 c, float4 r) {
    float2 centre = (r.xy + r.zw) * 0.5, radius = max((r.zw - r.xy) * 0.5, float2(1e-4));
    float k = length((c - centre) / radius);
    float d = (k - 1.0) * min(radius.x, radius.y);
    return clamp(0.5 - d, 0.0, 1.0);
}

vertex DBShapeIn dbShapeVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                               const device DBPrim *prims [[buffer(0)]],
                               constant DBFrame &frame [[buffer(1)]],
                               constant uint &first [[buffer(2)]]) {
    DBShapeIn out;
    out.position = dbCorner(prims[first + iid].box, vid, frame);
    out.prim = first + iid;
    return out;
}

fragment DBCoverage dbShape(DBShapeIn in [[stage_in]],
                            const device DBPrim *prims [[buffer(0)]],
                            constant DBFrame &frame [[buffer(1)]]) {
    DBPrim p = prims[in.prim];
    float s = frame.scale;
    float2 c = in.position.xy;
    float cov = 0.0;
    switch (p.kind) {
        case 0: cov = dbRect(c, p.a * s); break;
        case 1: cov = dbTrapezoid(c, p.a * s, p.b * s); break;
        default: cov = dbEllipse(c, p.a * s); break;
    }
    cov *= dbRect(c, p.clip * s);
    DBCoverage out;
    out.coverage = float4(0.0);
    out.coverage[p.channel] = cov;
    return out;
}

fragment DBMasks dbStroke(DBShapeIn in [[stage_in]],
                         const device DBPrim *prims [[buffer(0)]],
                         constant DBFrame &frame [[buffer(1)]],
                         uint4 masks [[color(2)]]) {
    DBPrim p = prims[in.prim];
    float s = frame.scale;
    float4 a = p.a * s, b = p.b * s, clip = p.clip * s;
    uint m = 0u;
    for (uint k = 0u; k < 32u; k++) {
        float2 q = in.position.xy + dbSample(k);
        if (q.x < clip.x || q.x >= clip.z || q.y < clip.y || q.y >= clip.w) continue;
        bool hit = p.kind == 2u ? dbInSegment(q, a, b.x, p.b.y > 0.5) : dbInQuad(q, a, b);
        if (hit) m |= 1u << k;
    }
    DBMasks out;
    out.masks = masks;
    out.masks[p.channel] |= m;
    return out;
}

vertex float4 dbCompositeVertex(uint vid [[vertex_id]],
                                constant DBFrame &frame [[buffer(1)]],
                                constant DBPack &pack [[buffer(2)]]) {
    return dbCorner(pack.bounds, vid, frame);
}

fragment DBCompositeOut dbComposite(float4 position [[position]],
                                    float4 coverage [[color(1)]],
                                    uint4 masks [[color(2)]],
                                    constant DBPack &pack [[buffer(2)]],
                                    constant DBFrame &frame [[buffer(1)]]) {
    float4 acc = float4(0.0);
    for (uint k = 0; k < pack.count; k++) {
        float cov = saturate(coverage[k] + float(popcount(masks[k])) / 32.0);
        float4 c = pack.colors[k] * cov;
        // Stationary wax tooth in the existing composite pass. No new texture,
        // draw call, allocation or changing noise. Keep the exact ink coverage
        // at edges; paper grain is subtle and pigment remains saturated.
        if (frame.pad > 0.5 && c.a > 0.0) {
            uint2 q = uint2(floor(position.xy));
            uint n = q.x * 1597334677u ^ q.y * 3812015801u;
            n ^= n >> 16u; n *= 2246822519u; n ^= n >> 13u;
            float tooth = float(n & 255u) / 255.0;
            float paper = dot(c.rgb / c.a, float3(0.299, 0.587, 0.114));
            if (paper > 0.75) c.rgb *= 0.955 + tooth * 0.045;
            else c.rgb = mix(c.rgb, c.a * float3(0.98, 0.93, 0.84),
                             tooth > 0.81 ? 0.22 : 0.025 * tooth);
        }
        acc = c + acc * (1.0 - c.a);
    }
    DBCompositeOut out;
    out.color = half4(acc);
    out.coverage = float4(0.0);
    out.masks = uint4(0u);
    return out;
}
