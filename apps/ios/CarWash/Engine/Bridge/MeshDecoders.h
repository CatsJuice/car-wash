//
//  MeshDecoders.h
//  CarWash
//
//  C bridge over the vendored Draco decoder and meshoptimizer codecs.
//
//  The glTF loader (Swift) is the only caller.  Everything is a plain C API so
//  that the file can be dropped into the Swift bridging header; the
//  implementation lives in MeshDecoders.mm and talks to the C++ decoders.
//

#ifndef CARWASH_MESH_DECODERS_H
#define CARWASH_MESH_DECODERS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Return codes for every function below.
enum {
    /// Success.
    CWDECODE_OK = 0,
    /// The stream is malformed, truncated or uses a feature that was not built in.
    CWDECODE_ERROR = 1,
    /// The data is not a Draco stream (or the handle is NULL).
    CWDECODE_NOT_SUPPORTED = 2,
    /// An argument was invalid (bad vertex/index size, output pointer, ...).
    CWDECODE_BAD_ARGUMENT = 3,
    /// The stream decoded but an attribute that was asked for does not exist.
    CWDECODE_NO_SUCH_ATTRIBUTE = 4
};

// MARK: - Draco (KHR_draco_mesh_compression)

/// An opaque decoded Draco mesh.  Decoding happens once, in `CWDracoOpen`; the
/// read functions can then be called in any order.
typedef struct CWDracoMesh CWDracoMesh;

/// Probes and fully decodes a Draco bitstream.
///
/// The returned handle owns the decoded mesh; release it with `CWDracoClose`.
/// Returns NULL on failure and leaves a description in `CWDracoLastError`.
CWDracoMesh *CWDracoOpen(const void *data, size_t size);

/// Number of points (vertices) in the mesh; indices index into this range.
uint32_t CWDracoVertexCount(const CWDracoMesh *mesh);

/// Number of triangles in the mesh (0 for a point cloud).
uint32_t CWDracoTriangleCount(const CWDracoMesh *mesh);

/// Writes `vertexCount * components` floats, one vertex after another.
///
/// `uniqueId` is the Draco attribute id from the glTF extension;
/// `components` is 1...4.  Attributes with fewer components than requested are
/// padded with zeros (the loader patches up w = 1 for tangents if it needs to).
int32_t CWDracoReadAttribute(const CWDracoMesh *mesh, int32_t uniqueId,
                             int32_t components, float *destination);

/// Writes `triangleCount * 3` uint32 vertex indices.
void CWDracoReadIndices(const CWDracoMesh *mesh, uint32_t *destination);

void CWDracoClose(CWDracoMesh *mesh);

/// Human readable reason for the last failure on this thread (never NULL).
const char *CWDracoLastError(void);

// MARK: - meshoptimizer (EXT_meshopt_compression)

/// Decodes a meshopt vertex buffer.
///
/// `vertexSize` is the stride in bytes of one destination vertex.  The
/// extension's optional filter has to be applied afterwards with
/// `CWMeshoptDecodeFilter`.
int32_t CWMeshoptDecodeVertex(void *destination, size_t vertexCount,
                              size_t vertexSize, const void *source,
                              size_t sourceSize);

/// Decodes a meshopt index buffer.  `indexSize` is 2 or 4 bytes.
int32_t CWMeshoptDecodeIndex(void *destination, size_t indexCount,
                             size_t indexSize, const void *source,
                             size_t sourceSize);

/// `EXT_meshopt_compression` filter kinds, matching the glTF enum.
enum {
    CWMESHOPT_FILTER_NONE = 0,
    CWMESHOPT_FILTER_OCTAHEDRAL = 1,
    CWMESHOPT_FILTER_QUATERNION = 2,
    CWMESHOPT_FILTER_EXPONENTIAL = 3
};

/// Applies an `EXT_meshopt_compression` filter in place to `count` elements of
/// `stride` bytes each (the extension calls this a filter "block").
int32_t CWMeshoptDecodeFilter(uint32_t filter, void *buffer, size_t count,
                              size_t stride);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // CARWASH_MESH_DECODERS_H
