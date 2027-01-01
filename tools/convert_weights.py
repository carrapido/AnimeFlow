import json
import pickle
import sys
import zipfile
from collections import OrderedDict
from pathlib import Path

import numpy as np


def rebuild_tensor(storage, offset, size, stride, *_):
    strides = [step * storage.itemsize for step in stride]
    return np.lib.stride_tricks.as_strided(storage[offset:], size, strides).copy()


class TensorOnlyUnpickler(pickle.Unpickler):
    ALLOWED = {
        ('collections', 'OrderedDict'): OrderedDict,
        ('torch', 'FloatStorage'): np.dtype('<f4'),
        ('torch._utils', '_rebuild_tensor_v2'): rebuild_tensor,
    }

    def __init__(self, archive, prefix):
        super().__init__(archive.open(f'{prefix}/data.pkl'))
        self.archive = archive
        self.prefix = prefix

    def find_class(self, module, name):
        return self.ALLOWED[(module, name)]

    def persistent_load(self, identifier):
        _, dtype, key, _, _ = identifier
        return np.frombuffer(self.archive.read(f'{self.prefix}/data/{key}'), dtype)


def load_state(path):
    with zipfile.ZipFile(path) as archive:
        prefix = archive.namelist()[0].split('/')[0]
        state = TensorOnlyUnpickler(archive, prefix).load()
    return {name.removeprefix('module.'): tensor for name, tensor in state.items()}


def write_model(state, folder):
    folder.mkdir(parents=True, exist_ok=True)
    manifest, offset = {}, 0
    with open(folder / 'weights.bin', 'wb') as weights:
        for name, tensor in state.items():
            weights.write(tensor.astype('<f4').tobytes())
            manifest[name] = {'shape': list(tensor.shape), 'offset': offset}
            offset += tensor.size * 4
    (folder / 'weights.json').write_text(json.dumps(manifest, indent=1))


if __name__ == '__main__':
    state = load_state(sys.argv[1])
    write_model(state, Path(sys.argv[2]))
    print(len(state), 'tensors', sum(tensor.size for tensor in state.values()), 'parameters')
