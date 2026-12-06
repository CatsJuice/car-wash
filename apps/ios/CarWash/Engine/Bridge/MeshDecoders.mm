//
//  MeshDecoders.mm
//  CarWash
//
//  Implementation of the Draco / meshoptimizer C bridge.
//

#import "MeshDecoders.h"

#include <algorithm>
#include <memory>
#include <new>
#include <string>

#include "draco/compression/decode.h"
#include "draco/core/decoder_buffer.h"
#include "draco/mesh/mesh.h"
#include "draco/point_cloud/point_cloud.h"

#include "meshoptimizer.h"

namespace {

thread_local std::string gDracoLastError;

void SetError(const char *message) {
    gDracoLastError = message ? message : "";
}

void SetError(const std::string &message) {
    gDracoLastError = message;
}

}  // namespace

struct CWDracoMesh {
    std::unique_ptr<draco::Mesh> mesh;
};

extern "C" {

// MARK: - Draco

CWDracoMesh *CWDracoOpen(const void *data, size_t size) {
    SetError("");
    if (data == nullptr || size == 0) {
        SetError("empty Draco stream");
        return nullptr;
    }

    draco::DecoderBuffer buffer;
    buffer.Init(static_cast<const char *>(data), size);

    draco::Decoder decoder;
    auto maybeMesh = decoder.DecodeMeshFromBuffer(&buffer);
    if (!maybeMesh.ok()) {
        SetError("Draco decode failed: " + maybeMesh.status().error_msg_string());
        return nullptr;
    }

    std::unique_ptr<draco::Mesh> mesh = std::move(maybeMesh).value();
    if (!mesh) {
        SetError("Draco returned no mesh");
        return nullptr;
    }

    auto *handle = new (std::nothrow) CWDracoMesh();
    if (handle == nullptr) {
        SetError("out of memory");
        return nullptr;
    }
    handle->mesh = std::move(mesh);
    return handle;
}

uint32_t CWDracoVertexCount(const CWDracoMesh *mesh) {
    if (mesh == nullptr || mesh->mesh == nullptr) return 0;
    return static_cast<uint32_t>(mesh->mesh->num_points());
}

uint32_t CWDracoTriangleCount(const CWDracoMesh *mesh) {
    if (mesh == nullptr || mesh->mesh == nullptr) return 0;
    return static_cast<uint32_t>(mesh->mesh->num_faces());
}

int32_t CWDracoReadAttribute(const CWDracoMesh *mesh, int32_t uniqueId,
                             int32_t components, float *destination) {
    if (mesh == nullptr || mesh->mesh == nullptr) return CWDECODE_NOT_SUPPORTED;
    if (destination == nullptr) return CWDECODE_BAD_ARGUMENT;
    if (components < 1 || components > 4) return CWDECODE_BAD_ARGUMENT;

    const draco::PointAttribute *attribute =
        mesh->mesh->GetAttributeByUniqueId(static_cast<uint32_t>(uniqueId));
    if (attribute == nullptr) {
        SetError("no Draco attribute with unique id " + std::to_string(uniqueId));
        return CWDECODE_NO_SUCH_ATTRIBUTE;
    }

    const uint32_t pointCount = CWDracoVertexCount(mesh);
    const int available = std::min<int>(attribute->num_components(), 4);
    const int written = std::min<int>(available, components);

    for (uint32_t point = 0; point < pointCount; ++point) {
        float value[4] = {0.0f, 0.0f, 0.0f, 0.0f};
        if (!attribute->ConvertValue<float>(attribute->mapped_index(draco::PointIndex(point)),
                                            static_cast<int8_t>(available), value)) {
            SetError("Draco attribute conversion failed");
            return CWDECODE_ERROR;
        }
        float *out = destination + static_cast<size_t>(point) * static_cast<size_t>(components);
        for (int c = 0; c < written; ++c) out[c] = value[c];
    }
    return CWDECODE_OK;
}

void CWDracoReadIndices(const CWDracoMesh *mesh, uint32_t *destination) {
    if (mesh == nullptr || mesh->mesh == nullptr || destination == nullptr) return;
    const draco::Mesh &m = *mesh->mesh;
    const uint32_t faceCount = static_cast<uint32_t>(m.num_faces());
    for (uint32_t f = 0; f < faceCount; ++f) {
        const draco::Mesh::Face &face = m.face(draco::FaceIndex(f));
        destination[f * 3 + 0] = face[0].value();
        destination[f * 3 + 1] = face[1].value();
        destination[f * 3 + 2] = face[2].value();
    }
}

void CWDracoClose(CWDracoMesh *mesh) {
    delete mesh;
}

const char *CWDracoLastError(void) {
    return gDracoLastError.c_str();
}

// MARK: - meshoptimizer

int32_t CWMeshoptDecodeVertex(void *destination, size_t vertexCount,
                              size_t vertexSize, const void *source,
                              size_t sourceSize) {
    if (destination == nullptr || source == nullptr) return CWDECODE_BAD_ARGUMENT;
    if (vertexCount == 0) return CWDECODE_OK;
    if (vertexSize == 0) return CWDECODE_BAD_ARGUMENT;
    const int result = meshopt_decodeVertexBuffer(destination, vertexCount, vertexSize,
                                                  static_cast<const unsigned char *>(source),
                                                  sourceSize);
    return result == 0 ? CWDECODE_OK : CWDECODE_ERROR;
}

int32_t CWMeshoptDecodeIndex(void *destination, size_t indexCount,
                             size_t indexSize, const void *source,
                             size_t sourceSize) {
    if (destination == nullptr || source == nullptr) return CWDECODE_BAD_ARGUMENT;
    if (indexCount == 0) return CWDECODE_OK;
    if (indexSize != 2 && indexSize != 4) return CWDECODE_BAD_ARGUMENT;
    const int result = meshopt_decodeIndexBuffer(destination, indexCount, indexSize,
                                                 static_cast<const unsigned char *>(source),
                                                 sourceSize);
    return result == 0 ? CWDECODE_OK : CWDECODE_ERROR;
}

int32_t CWMeshoptDecodeFilter(uint32_t filter, void *buffer, size_t count,
                              size_t stride) {
    if (buffer == nullptr) return CWDECODE_BAD_ARGUMENT;
    switch (filter) {
        case CWMESHOPT_FILTER_NONE:
            return CWDECODE_OK;
        case CWMESHOPT_FILTER_OCTAHEDRAL:
            meshopt_decodeFilterOct(buffer, count, stride);
            return CWDECODE_OK;
        case CWMESHOPT_FILTER_QUATERNION:
            meshopt_decodeFilterQuat(buffer, count, stride);
            return CWDECODE_OK;
        case CWMESHOPT_FILTER_EXPONENTIAL:
            meshopt_decodeFilterExp(buffer, count, stride);
            return CWDECODE_OK;
        default:
            return CWDECODE_BAD_ARGUMENT;
    }
}

}  // extern "C"
