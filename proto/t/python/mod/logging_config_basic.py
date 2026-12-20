# SPDX-License-Identifier: MIT
import logging.config
logging.config.dictConfig(dict(version=1,disable_existing_loggers=False,
    formatters={'f':{'format':'%(name)s %(message)s'}},
    handlers={'out':dict(formatter='f',stream='ext://sys.stdout',**{'class':'logging.StreamHandler'})},
    loggers={'a':dict(level='DEBUG',handlers=['out'],propagate=[])},
    root=dict(level='INFO',handlers=['out'])))
logging.getLogger('a.b').debug('test')
logging.info('root')
import tempfile, os
with tempfile.TemporaryDirectory() as d:
    p=os.path.join(d,'log')
    logging.config.dictConfig(dict(version=1,
        handlers={'file':{'class':'logging.FileHandler','filename':p,'mode':'w'}},
        root={'handlers':['file']}))
    logging.error('hello')
    logging.shutdown()
    with open(p) as f: print(f.read().strip())
