# SPDX-License-Identifier: MIT
from email import message_from_string, policy
from email.message import EmailMessage, Message

class Custom(EmailMessage):
    pass

p = policy.default.clone(message_factory=Custom)
print(type(message_from_string('X: ok', policy=p)).__name__)
print(type(message_from_string('X: ok', Message, policy=p)).__name__)
print(message_from_string.__name__)
