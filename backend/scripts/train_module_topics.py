"""Train portable, advisory read-topic classifiers without accessing customer data."""
import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))


def main():
    import numpy as np
    import tensorflow as tf
    from app.ai_operator.module_intents import TOPICS, dataset, fingerprint, read
    from app.ai_operator.local_tensorflow import forward

    parser = argparse.ArgumentParser()
    parser.add_argument('--output', type=Path, required=True)
    folder = parser.parse_args().output
    folder.mkdir(parents=True, exist_ok=True)
    tf.config.set_visible_devices([], 'GPU')
    tf.config.threading.set_intra_op_parallelism_threads(2)
    tf.config.threading.set_inter_op_parallelism_threads(1)
    tf.config.experimental.enable_op_determinism()
    rows, idf, vectors = dataset()
    vocab = sorted(idf)
    data = dict(corpus=fingerprint(), vocabulary=vocab, idf=[idf[w] for w in vocab],
                tensorflow_version=tf.__version__, models={})
    report = {}
    for index, (module, topics) in enumerate(TOPICS.items()):
        tf.keras.utils.set_random_seed(910 + index)
        labels = sorted(topics)
        indices = [i for i, r in enumerate(rows) if r['module'] == module]
        x = np.array([[vectors[i].get(w, 0) for w in vocab] for i in indices], dtype='float32')
        y = np.array([labels.index(rows[i]['intent']) for i in indices])
        net = tf.keras.Sequential([tf.keras.Input((len(vocab),)), tf.keras.layers.Dense(24, activation='relu'),
                                   tf.keras.layers.Dense(len(labels), activation='softmax')])
        net.compile(optimizer=tf.keras.optimizers.Adam(.025), loss='sparse_categorical_crossentropy')
        for _ in range(100):
            net.train_on_batch(x, y)
        weights = dict(zip(('w1', 'b1', 'w2', 'b2'), (w.tolist() for w in net.get_weights())))
        data['models'][module] = dict(labels=labels, **weights)
        probabilities = net(x).numpy()
        portable = np.array([forward(dict(enumerate(row.tolist())), weights) for row in x])
        error = float(np.max(np.abs(probabilities - portable)))
        if not error <= 1e-5 or not np.array_equal(probabilities.argmax(axis=1), y):
            raise RuntimeError(f'Fit or parity failed for {module}')
        net.save(folder / f'{module}.keras')
        report[module] = dict(examples=len(indices), portable_max_error=error)
        print(module, report[module], flush=True)
    pending = folder / 'topics.pending'
    pending.write_text(json.dumps(data, separators=(',', ':')), encoding='utf-8')
    read(pending, pending.stat().st_mtime_ns, pending.stat().st_size)
    pending.replace(folder / 'topics.json')
    (folder / 'topics-evaluation.json').write_text(json.dumps(report, indent=2), encoding='utf-8')


if __name__ == '__main__':
    main()
