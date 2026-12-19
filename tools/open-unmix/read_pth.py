"""Read a legacy (pre-zip) torch state_dict without torch, allowing only tensor rebuilding."""
import collections, pickle, struct, sys
import numpy as np

DTYPES = {"FloatStorage": np.float32, "DoubleStorage": np.float64, "LongStorage": np.int64,
          "IntStorage": np.int32, "HalfStorage": np.float16, "ByteStorage": np.uint8, "BoolStorage": np.bool_}

class StorageType:
    def __init__(self, name): self.name = name

class Storage:
    def __init__(self, dtype, numel): self.dtype, self.numel, self.data = dtype, numel, None

class TensorRef:
    def __init__(self, storage, offset, size, stride): self.storage, self.offset, self.size, self.stride = storage, offset, size, stride
    def array(self):
        a = self.storage.data
        item = a.itemsize
        return np.lib.stride_tricks.as_strided(a[self.offset:], shape=self.size, strides=[s * item for s in self.stride]).copy()

def rebuild_tensor_v2(storage, offset, size, stride, requires_grad=False, hooks=None, *rest):
    return TensorRef(storage, offset, tuple(size), tuple(stride))

class Restricted(pickle.Unpickler):
    def __init__(self, f, storages):
        super().__init__(f); self.storages = storages
    def find_class(self, module, name):
        if (module, name) == ("torch._utils", "_rebuild_tensor_v2"): return rebuild_tensor_v2
        if (module, name) == ("collections", "OrderedDict"): return collections.OrderedDict
        if module == "torch" and name in DTYPES: return StorageType(name)
        raise pickle.UnpicklingError(f"not allowed: {module}.{name}")
    def persistent_load(self, pid):
        kind = pid[0]
        if kind != "storage": raise pickle.UnpicklingError(f"persistent id {kind}")
        stype, key, _location, numel, view = pid[1:]
        if key not in self.storages: self.storages[key] = Storage(DTYPES[stype.name], numel)
        if view is not None: raise pickle.UnpicklingError("storage views not supported")
        return self.storages[key]

class Plain(pickle.Unpickler):
    def find_class(self, module, name): raise pickle.UnpicklingError(f"not allowed: {module}.{name}")

def load(path):
    storages = {}
    with open(path, "rb") as f:
        magic = Plain(f).load(); proto = Plain(f).load(); _info = Plain(f).load()
        assert magic == 0x1950a86a20f9469cfc6c and proto == 1001, (magic, proto)
        result = Restricted(f, storages).load()
        keys = Plain(f).load()
        for k in keys:
            s = storages[k]
            (n,) = struct.unpack("<q", f.read(8))
            assert n == s.numel
            s.data = np.frombuffer(f.read(n * np.dtype(s.dtype).itemsize), dtype=s.dtype)
        assert f.read(1) == b""
    return {k: (v.array() if isinstance(v, TensorRef) else v) for k, v in result.items()}

if __name__ == "__main__":
    sd = load(sys.argv[1])
    for k, v in sd.items():
        print(k, getattr(v, "shape", v), getattr(v, "dtype", ""))
