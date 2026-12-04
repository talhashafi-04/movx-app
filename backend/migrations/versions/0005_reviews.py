"""App 1.16, expand only: admin reviews in their own table (A16).

Each review is a row, so re-reviewing a delivery keeps the earlier one. The latest review is still copied to
deliveries.label_*, bin, reviewed_at and reviewed_by until the contract revision.

Revision ID: 0005
Revises: 0004
"""
from alembic import op
import sqlalchemy as sa

revision = '0005'
down_revision = '0004'
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        'reviews',
        sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
        sa.Column('delivery_id', sa.String(64), sa.ForeignKey('deliveries.id', ondelete='CASCADE'), nullable=False),
        sa.Column('reviewer_id', sa.String(36), sa.ForeignKey('users.id', ondelete='SET NULL'), nullable=True),
        sa.Column('ah', sa.Integer(), nullable=False),
        sa.Column('br', sa.Integer(), nullable=False),
        sa.Column('bin', sa.String(16), nullable=False),
        sa.Column('at', sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index('ix_reviews_delivery_id', 'reviews', ['delivery_id'])
    op.execute("insert into reviews (delivery_id, reviewer_id, ah, br, bin, at) "
               "select id, reviewed_by, label_ah, label_br, bin, reviewed_at from deliveries "
               "where reviewed_at is not null and label_ah is not null and label_br is not null and bin is not null")


def downgrade():
    op.drop_index('ix_reviews_delivery_id', 'reviews')
    op.drop_table('reviews')
