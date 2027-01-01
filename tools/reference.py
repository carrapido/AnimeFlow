import sys
from pathlib import Path

import numpy as np

from convert_weights import load_state


def leaky(x):
    return np.where(x > 0, x, 0.2 * x)


def conv(x, weight, bias, stride=1):
    padded = np.pad(x, ((0, 0), (1, 1), (1, 1)))
    windows = np.lib.stride_tricks.sliding_window_view(padded, (3, 3), axis=(1, 2))[:, ::stride, ::stride]
    return np.einsum('chwij,ocij->ohw', windows, weight, optimize=True) + bias[:, None, None]


def conv_transpose(x, weight, bias):
    _, height, width = x.shape
    full = np.zeros((weight.shape[1], height * 2 + 2, width * 2 + 2))
    for row in range(4):
        for column in range(4):
            full[:, row:row + height * 2:2, column:column + width * 2:2] += np.einsum('chw,co->ohw', x, weight[:, :, row, column])
    return full[:, 1:-1, 1:-1] + bias[:, None, None]


def pixel_shuffle(x):
    channels, height, width = x.shape
    return x.reshape(channels // 4, 2, 2, height, width).transpose(0, 3, 1, 4, 2).reshape(channels // 4, height * 2, width * 2)


def sample(x, rows, columns):
    _, height, width = x.shape
    rows, columns = np.clip(rows, 0, height - 1), np.clip(columns, 0, width - 1)
    top, left = np.floor(rows).astype(int), np.floor(columns).astype(int)
    bottom, right = np.minimum(top + 1, height - 1), np.minimum(left + 1, width - 1)
    down, across = rows - top, columns - left
    upper = x[:, top, left] * (1 - across) + x[:, top, right] * across
    lower = x[:, bottom, left] * (1 - across) + x[:, bottom, right] * across
    return upper * (1 - down) + lower * down


def resize(x, factor):
    height, width = int(x.shape[1] * factor), int(x.shape[2] * factor)
    rows, columns = (np.arange(height) + .5) / factor - .5, (np.arange(width) + .5) / factor - .5
    return sample(x, *np.meshgrid(rows, columns, indexing='ij'))


def warp(x, flow):
    rows, columns = np.meshgrid(np.arange(x.shape[1]), np.arange(x.shape[2]), indexing='ij')
    return sample(x, rows + flow[1], columns + flow[0])


class Reference:
    def __init__(self, state):
        self.state = {name: tensor.astype(np.float64) for name, tensor in state.items()}

    def layer(self, operation, x, name, *options):
        return operation(x, self.state[f'{name}.weight'], self.state[f'{name}.bias'], *options)

    def encode(self, image):
        x = leaky(self.layer(conv, image, 'encode.cnn0', 2))
        x = leaky(self.layer(conv, x, 'encode.cnn1'))
        x = leaky(self.layer(conv, x, 'encode.cnn2'))
        return self.layer(conv_transpose, x, 'encode.cnn3')

    def block(self, index, x, flow, scale):
        x = resize(x, 1 / scale)
        if flow is not None:
            x = np.concatenate((x, resize(flow, 1 / scale) / scale))
        x = leaky(self.layer(conv, x, f'block{index}.conv0.0.0', 2))
        x = leaky(self.layer(conv, x, f'block{index}.conv0.1.0', 2))
        for step in range(8):
            name = f'block{index}.convblock.{step}'
            x = leaky(self.layer(conv, x, f'{name}.conv') * self.state[f'{name}.beta'][0] + x)
        x = resize(pixel_shuffle(self.layer(conv_transpose, x, f'block{index}.lastconv.0')), scale)
        return x[:4] * scale, x[4:5]

    def interpolate(self, first, second, phase, reduction=1):
        time = np.full((1, *first.shape[1:]), phase)
        features = self.encode(first), self.encode(second)
        flow, mask = self.block(0, np.concatenate((first, second, *features, time)), None, 8 * reduction)
        for index, scale in ((1, 4), (2, 2), (3, 1)):
            warped = [warp(source, flow[part]) for source, part in
                      ((first, slice(0, 2)), (second, slice(2, 4)), (features[0], slice(0, 2)), (features[1], slice(2, 4)))]
            change, mask = self.block(index, np.concatenate((*warped, time, mask)), flow, scale * reduction)
            flow = flow + change
        weight = 1 / (1 + np.exp(-mask))
        return warp(first, flow[:2]) * weight + warp(second, flow[2:]) * (1 - weight)


def synthetic_pair(height=64, width=128):
    rows, columns = np.meshgrid(np.arange(height), np.arange(width), indexing='ij')
    texture = lambda shift: np.stack([.5 + .4 * np.sin((columns - shift) / period) * np.cos(rows / (period + 2)) for period in (4, 7, 11)])
    return texture(0), texture(6)


if __name__ == '__main__':
    first, second = synthetic_pair()
    reference = Reference(load_state(sys.argv[1]))
    expected = reference.interpolate(first, second, .3)
    large = reference.interpolate(first, second, .3, reduction=2)
    folder = Path(sys.argv[2])
    folder.mkdir(parents=True, exist_ok=True)
    for name, image in (('first', first), ('second', second), ('expected', expected), ('expected_large', large)):
        image.transpose(1, 2, 0).astype('<f4').tofile(folder / f'{name}.f32')
    print('range', expected.min().round(3), expected.max().round(3), 'finite', np.isfinite(expected).all())
